/// Board naming and removal actions shared by the tabs, rail and shortcuts.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/rust/api/keyboard.dart';
import 'package:upeg/src/rust/api/pegboard.dart' show BoardDto;
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/inline_draft_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/widgets/no_transition_dialog.dart';

/// Show the "+ board" text dialog. On submit it calls `createBoard`
/// and switches the current-board selection to the new key so the
/// user lands on their fresh tab immediately.
Future<void> promptCreateBoard(BuildContext context, WidgetRef ref) async {
  final title = await showNoTransitionDialog<String>(
    context: context,
    builder: (_) => const _BoardNameDialog(
      dialogKey: Key('create-board-dialog'),
      fieldKey: Key('create-board-field'),
      submitKey: Key('create-board-submit'),
      titleKey: 'desktop.tab.create_prompt',
      hintTextKey: 'desktop.tab.new_placeholder',
      submitLabelKey: 'desktop.tab.create_confirm',
    ),
  );
  final raw = title?.trim();
  if (!context.mounted || raw == null || raw.isEmpty) return;
  final String key;
  try {
    key = ref.read(boardCreatorProvider)(raw);
  } on Object catch (err, stack) {
    debugPrint('createBoard failed: $err');
    debugPrint(stack.toString());
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tRead(ref, 'desktop.tab.create_failed'))),
      );
    }
    return;
  }
  ref.invalidate(boardsProvider);
  ref.read(currentBoardKeyProvider.notifier).select(BoardKey.parse(key));
}

Future<void> promptRenameBoard(
  BuildContext context,
  WidgetRef ref,
  BoardDto board,
) async {
  final next = await showNoTransitionDialog<String>(
    context: context,
    builder: (_) => _BoardNameDialog(
      dialogKey: Key('rename-board-dialog-${board.key}'),
      fieldKey: const Key('rename-board-field'),
      submitKey: const Key('rename-board-submit'),
      titleKey: 'desktop.tab.rename_prompt_titled',
      titleArgs: {'title': board.title},
      initialValue: board.title,
      submitLabelKey: 'desktop.tab.rename_confirm_title',
    ),
  );
  final raw = next?.trim();
  if (!context.mounted || raw == null || raw.isEmpty || raw == board.title) {
    return;
  }
  try {
    ref.read(boardRenamerProvider)(board.key, raw);
  } on Object catch (err, stack) {
    debugPrint('renameBoard failed: $err');
    debugPrint(stack.toString());
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tRead(ref, 'desktop.tab.rename_failed'))),
      );
    }
    return;
  }
  ref.invalidate(boardsProvider);
}

Future<void> confirmDeleteBoard(
  BuildContext context,
  WidgetRef ref,
  BoardDto board,
) async {
  final outcomes = ref.read(lastOutcomeProvider.notifier);
  if (outcomes.contextChanging) return;
  final epoch = outcomes.contextEpoch;
  final ok = await showNoTransitionDialog<bool>(
    context: context,
    builder: (_) => _ConfirmDeleteBoardDialog(board: board),
  );
  if (ok != true ||
      !context.mounted ||
      outcomes.contextChanging ||
      outcomes.contextEpoch != epoch) {
    return;
  }
  final deletedBoardKey = BoardKey.parse(board.key);
  await outcomes.flushBoard(deletedBoardKey);
  if (!context.mounted ||
      outcomes.contextChanging ||
      outcomes.contextEpoch != epoch) {
    return;
  }
  try {
    ref.read(boardDeleterProvider)(board.key);
  } on Object catch (err, stack) {
    debugPrint('deleteBoard failed: $err');
    debugPrint(stack.toString());
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tRead(ref, 'desktop.tab.delete_failed'))),
      );
    }
    return;
  }
  ref.read(inlineDraftProvider).clearBoard(deletedBoardKey);
  ref.read(lastOutcomeProvider.notifier).clearBoard(deletedBoardKey);
  // If the user deleted the active board, drop the selection so the
  // BoardPage never sits on a null body while other boards remain.
  if (ref.read(currentBoardKeyProvider)?.value == board.key) {
    final fallback = _firstRemainingBoardKey(
      ref.read(boardsProvider).value ?? const <BoardDto>[],
      deletedKey: board.key,
    );
    if (fallback == null) {
      ref.read(currentBoardKeyProvider.notifier).clear();
    } else {
      ref.read(currentBoardKeyProvider.notifier).select(fallback);
    }
  }
  ref.invalidate(boardsProvider);
}

BoardKey? _firstRemainingBoardKey(
  List<BoardDto> boards, {
  required String deletedKey,
}) {
  for (final board in boards) {
    if (board.key != deletedKey) {
      return BoardKey.parse(board.key);
    }
  }
  return null;
}

class _BoardNameDialog extends ConsumerStatefulWidget {
  const _BoardNameDialog({
    required this.dialogKey,
    required this.fieldKey,
    required this.submitKey,
    required this.titleKey,
    required this.submitLabelKey,
    this.titleArgs,
    this.initialValue = '',
    this.hintTextKey,
  });

  final Key dialogKey;
  final Key fieldKey;
  final Key submitKey;

  /// Catalog key (+ optional `{placeholder}` args) for the dialog title.
  final String titleKey;
  final Map<String, String>? titleArgs;

  /// Catalog key for the submit button label.
  final String submitLabelKey;
  final String initialValue;

  /// Catalog key for the text-field hint (`null` = no hint).
  final String? hintTextKey;

  @override
  ConsumerState<_BoardNameDialog> createState() => _BoardNameDialogState();
}

class _BoardNameDialogState extends ConsumerState<_BoardNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (primaryFocusHasActiveTextComposition() &&
        (event.logicalKey == LogicalKeyboardKey.escape ||
            keyboardLabelForEvent(event) == 'Enter')) {
      return KeyEventResult.skipRemainingHandlers;
    }
    final cmd = resolveKeyboardCommand(
      ref,
      event,
      scope: KeyboardScopeDto.boardEditor,
    );
    return switch (cmd) {
      KeyboardCommandDto_Commit() => _commit(),
      KeyboardCommandDto_Cancel() => _cancel(),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _commit() {
    Navigator.of(context).pop(_controller.text);
    return KeyEventResult.handled;
  }

  KeyEventResult _cancel() {
    Navigator.of(context).pop();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _onKeyEvent,
      child: AlertDialog(
        key: widget.dialogKey,
        title: Text(t(ref, widget.titleKey, widget.titleArgs)),
        content: TextField(
          key: widget.fieldKey,
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: widget.hintTextKey == null
                ? null
                : t(ref, widget.hintTextKey!),
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t(ref, 'desktop.tab.remove_cancel')),
          ),
          TextButton(
            key: widget.submitKey,
            onPressed: () => Navigator.of(context).pop(_controller.text),
            child: Text(t(ref, widget.submitLabelKey)),
          ),
        ],
      ),
    );
  }
}

class _ConfirmDeleteBoardDialog extends ConsumerWidget {
  const _ConfirmDeleteBoardDialog({required this.board});

  final BoardDto board;

  KeyEventResult _onKeyEvent(
    BuildContext context,
    WidgetRef ref,
    KeyEvent event,
  ) {
    final cmd = resolveKeyboardCommand(
      ref,
      event,
      scope: KeyboardScopeDto.confirmDelete,
    );
    return switch (cmd) {
      KeyboardCommandDto_Confirm() => _close(context, confirmed: true),
      KeyboardCommandDto_Cancel() => _close(context, confirmed: false),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _close(BuildContext context, {required bool confirmed}) {
    Navigator.of(context).pop(confirmed);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) => _onKeyEvent(context, ref, event),
      child: AlertDialog(
        key: Key('delete-board-dialog-${board.key}'),
        title: Text(
          t(ref, 'desktop.tab.remove_confirm', {'title': board.title}),
        ),
        content: Text(t(ref, 'desktop.tab.remove_confirm_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t(ref, 'desktop.tab.remove_cancel')),
          ),
          TextButton(
            key: const Key('delete-board-submit'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t(ref, 'desktop.tab.remove_confirm_ok')),
          ),
        ],
      ),
    );
  }
}
