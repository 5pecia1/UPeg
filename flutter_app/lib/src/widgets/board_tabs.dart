/// Board tabs share one header with search and wrap below it on narrow screens.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/brand/app_brand.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/platform/keyboard_label.dart';
import 'package:upeg/src/rust/api/pegboard.dart' show BoardDto;
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_details_dialog.dart';
import 'package:upeg/src/widgets/board_details_keys.dart';
import 'package:upeg/src/widgets/board_tabs/board_dialogs.dart';
import 'package:upeg/src/widgets/board_tabs/workbench_insets.dart';
import 'package:upeg/src/widgets/board_tabs/board_preview.dart';
import 'package:upeg/src/widgets/board_tabs/reveal_selection.dart';
import 'package:upeg/src/widgets/cheatsheet_overlay.dart';
import 'package:upeg/src/widgets/control_focus_ring.dart';
import 'package:upeg/src/widgets/popover.dart';

export 'package:upeg/src/widgets/board_tabs/board_dialogs.dart';

enum BoardMenuAction { details, rename, delete, shortcuts }

enum _ToolbarAction { details, shortcuts, settings }

typedef _BoardCommands = ({
  VoidCallback create,
  ValueChanged<BoardDto> rename,
  ValueChanged<BoardDto> delete,
});

typedef _ToolbarSelection = ({_ToolbarAction action, String? boardKey});

class BoardTabs extends ConsumerWidget {
  const BoardTabs({
    required this.onOpenToolDirectory,
    required this.onOpenPalette,
    required this.onOpenSettings,
    this.workspace,
    super.key,
  });

  final VoidCallback onOpenPalette;
  final VoidCallback onOpenToolDirectory;
  final VoidCallback onOpenSettings;

  final Widget? workspace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final selected = ref.watch(currentBoardKeyProvider)?.value;
    final boards = ref.watch(boardsProvider);
    final _BoardCommands commands = (
      create: () => unawaited(promptCreateBoard(context, ref)),
      rename: (item) => unawaited(promptRenameBoard(context, ref, item)),
      delete: (item) => unawaited(confirmDeleteBoard(context, ref, item)),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final compact = width < 720;
        final large = MediaQuery.textScalerOf(context).scale(14) > 18;
        final stacked = width < 940 || (large && width < 1120);
        final tabList = boards.when(
          loading: () => const LinearProgressIndicator(minHeight: 2),
          error: (err, _) => Text(
            t(ref, 'desktop.tab.load_failed', {'msg': '$err'}),
            style: TextStyle(color: tokens.fg2),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          data: (list) => _BoardList(
            boards: list,
            selected: selected,
            commands: commands,
            compact: compact,
          ),
        );
        final wordmark = AppBrand(
          color: tokens.fg,
          small: compact,
          markOnly: width < 360 || large && width < 460,
        );
        final search = _ToolBar(
          onOpenPalette: onOpenPalette,
          onOpenToolDirectory: onOpenToolDirectory,
          onOpenSettings: onOpenSettings,
          compact: compact,
          selected: selected,
        );
        final row = Row(
          children: [
            wordmark,
            SizedBox(width: compact ? 12 : 22),
            if (!stacked) ...[
              SizedBox(
                height: 25,
                child: VerticalDivider(width: 1, color: tokens.line),
              ),
              const SizedBox(width: 18),
              Expanded(child: tabList),
              const SizedBox(width: 12),
              SizedBox(
                width: (width * .415).clamp(335.0, 520.0),
                child: search,
              ),
            ] else
              Expanded(child: search),
          ],
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              key: const Key('board-header'),
              color: tokens.header,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: workbenchInset(width),
                  vertical: stacked ? 8 : 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(height: stacked ? 46 : 48, child: row),
                    if (stacked) ...[
                      const SizedBox(height: 4),
                      SizedBox(height: 46, child: tabList),
                    ],
                  ],
                ),
              ),
            ),
            if (workspace != null) Expanded(child: workspace!),
          ],
        );
      },
    );
  }
}

class _BoardList extends ConsumerWidget {
  const _BoardList({
    required this.commands,
    required this.boards,
    required this.selected,
    required this.compact,
  });

  final _BoardCommands commands;
  final List<BoardDto> boards;
  final String? selected;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    return Row(
      children: [
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 3,
              children: [
                for (final board in boards)
                  // Keep the tooltip's traversal anchor outside the merged tab. Flutter
                  // sends anchors to native accessibility even when the tab hides its children.
                  Tooltip(
                    key: ValueKey(board.key),
                    excludeFromSemantics: true,
                    triggerMode: TooltipTriggerMode.manual,
                    richMessage: TextSpan(
                      children: [
                        WidgetSpan(
                          child: BoardPreview(
                            boardKey: board.key,
                            active: selected == board.key,
                          ),
                          alignment: PlaceholderAlignment.middle,
                        ),
                        TextSpan(text: '  ${board.title}'),
                      ],
                    ),
                    child: _BoardTabButton(
                      key: ValueKey('board-tab-${board.key}'),
                      board: board,
                      compact: compact,
                      active: selected == board.key,
                      onTap: () => ref
                          .read(currentBoardKeyProvider.notifier)
                          .select(BoardKey.parse(board.key)),
                      onRename: () => commands.rename(board),
                      onDelete: () => commands.delete(board),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          key: const Key('add-board-btn'),
          onPressed: commands.create,
          tooltip: t(ref, 'desktop.tab.create_prompt'),
          icon: Icon(Icons.add_rounded, color: tokens.fg3, size: 19),
        ),
        if (!compact)
          IconButton(
            key: BoardDetailsKeys.open,
            onPressed: selected == null
                ? null
                : () => showBoardDetailsDialog(context, selected!),
            tooltip: t(ref, 'board.details.open'),
            icon: Icon(Icons.info_outline_rounded, color: tokens.fg3, size: 17),
          ),
      ],
    );
  }
}

class _BoardTabButton extends ConsumerWidget {
  const _BoardTabButton({
    required this.board,
    required this.active,
    required this.compact,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
    super.key,
  });

  final BoardDto board;
  final bool active;
  final bool compact;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  Future<void> _showContextMenu(
    BuildContext context,
    WidgetRef ref,
    Offset globalPosition,
  ) {
    return showUpegPopover<BoardMenuAction>(
      context: context,
      globalPosition: globalPosition,
      items: [
        UpegPopoverItem<BoardMenuAction>(
          key: Key('board-menu-rename-${board.key}'),
          value: BoardMenuAction.rename,
          label: tRead(ref, 'desktop.tab.menu_rename'),
        ),
        UpegPopoverItem<BoardMenuAction>(
          key: Key('board-menu-delete-${board.key}'),
          value: BoardMenuAction.delete,
          label: tRead(ref, 'desktop.tab.menu_delete'),
        ),
        UpegPopoverItem<BoardMenuAction>(
          value: BoardMenuAction.details,
          label: tRead(ref, 'board.details.open'),
        ),
        UpegPopoverItem<BoardMenuAction>(
          value: BoardMenuAction.shortcuts,
          label: tRead(ref, 'workspace.shortcuts'),
        ),
      ],
    ).then((value) {
      switch (value) {
        case BoardMenuAction.details:
          if (context.mounted) {
            unawaited(showBoardDetailsDialog(context, board.key));
          }
        case BoardMenuAction.shortcuts:
          if (context.mounted) {
            unawaited(showCheatsheetOverlay(context));
          }
        case BoardMenuAction.rename:
          onRename();
        case BoardMenuAction.delete:
          onDelete();
        case null:
          break;
      }
    });
  }

  Future<void> _showKeyboardContextMenu(BuildContext context, WidgetRef ref) {
    final renderObject = context.findRenderObject();
    final box = renderObject is RenderBox ? renderObject : null;
    final position = box == null
        ? Offset.zero
        : box.localToGlobal(Offset(0, box.size.height));
    return _showContextMenu(context, ref, position);
  }

  KeyEventResult _handleKey(
    BuildContext context,
    WidgetRef ref,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (isKeyboardContextMenuEvent(event)) {
      unawaited(_showKeyboardContextMenu(context, ref));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final ink = active ? tokens.activeFg : tokens.fg2;
    final icon = switch (board.key) {
      'dev' => Icons.code_rounded,
      'trading' => Icons.show_chart_rounded,
      'personal' => Icons.person_outline_rounded,
      _ => Icons.dashboard_outlined,
    };
    final name = Text(
      board.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: ink,
        fontSize: compact ? 14 : 15,
        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
      ),
    );
    return RevealSelection(
      selected: active,
      child: MergeSemantics(
        child: Semantics(
          selected: active,
          button: true,
          onTap: onTap,
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) => _handleKey(context, ref, event),
            child: GestureDetector(
              onSecondaryTapDown: (details) => unawaited(
                _showContextMenu(context, ref, details.globalPosition),
              ),
              onLongPressStart: (details) => unawaited(
                _showContextMenu(context, ref, details.globalPosition),
              ),
              child: _NavigationTile(
                active: active,
                onTap: onTap,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!compact || active) ...[
                      Icon(icon, color: ink, size: 17),
                      const SizedBox(width: 7),
                    ],
                    Flexible(child: name),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationTile extends StatelessWidget {
  const _NavigationTile({
    required this.onTap,
    required this.child,
    this.active = false,
  });
  final VoidCallback onTap;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(UpegSizing.radius2);
    return ControlFocusRing(
      color: context.upeg.focusRing,
      child: Ink(
        decoration: BoxDecoration(
          color: active ? context.upeg.activeBg : Colors.transparent,
          borderRadius: radius,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: context.upeg.fg.withValues(alpha: 0.06),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 44,
              minHeight: 44,
              maxWidth: 210,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolBar extends ConsumerWidget {
  const _ToolBar({
    required this.onOpenPalette,
    required this.onOpenToolDirectory,
    required this.onOpenSettings,
    required this.compact,
    required this.selected,
  });

  final VoidCallback onOpenPalette;
  final VoidCallback onOpenToolDirectory;
  final VoidCallback onOpenSettings;
  final bool compact;
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
    builder: (context, box) {
      final large = MediaQuery.textScalerOf(context).scale(14) > 18;
      final tiny = box.maxWidth < 212 || large && box.maxWidth < 300;
      final directory = t(
        ref,
        compact ? 'board.canvas.add_tool' : 'directory.title',
      );
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Expanded(child: _SearchLauncher(onTap: onOpenPalette)),
          SizedBox(width: compact ? 6 : 12),
          if (tiny)
            IconButton.filled(
              key: const Key('open-tool-directory-btn'),
              onPressed: onOpenToolDirectory,
              tooltip: directory,
              style: IconButton.styleFrom(
                minimumSize: const Size.square(44),
                visualDensity: VisualDensity.standard,
              ),
              icon: const Icon(Icons.grid_view_rounded, size: 19),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * .45),
              child: FilledButton(
                key: const Key('open-tool-directory-btn'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  visualDensity: VisualDensity.standard,
                  padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 16),
                ),
                onPressed: onOpenToolDirectory,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!compact && !large) ...[
                      const Icon(Icons.grid_view_rounded, size: 17),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        directory,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13 : 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          SizedBox(width: compact ? 3 : 10),
          if (compact)
            _moreButton(context, ref)
          else
            IconButton(
              key: const Key('open-settings-btn'),
              tooltip: t(ref, 'desktop.tab.settings'),
              onPressed: onOpenSettings,
              icon: Icon(
                Icons.settings_outlined,
                color: context.upeg.fg2,
                size: 20,
              ),
            ),
        ],
      );
    },
  );
  Widget _moreButton(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    return ControlFocusRing(
      color: tokens.focusRing,
      child: PopupMenuButton<_ToolbarSelection>(
        key: const Key('board-more-actions-btn'),
        tooltip: t(ref, 'desktop.tab.more'),
        icon: Icon(Icons.more_horiz, size: 22, color: tokens.fg2),
        constraints: const BoxConstraints(minWidth: 180),
        padding: EdgeInsets.zero,
        color: tokens.surface,
        surfaceTintColor: Colors.transparent,
        onSelected: (selection) {
          switch (selection.action) {
            case _ToolbarAction.details:
              unawaited(showBoardDetailsDialog(context, selection.boardKey!));
            case _ToolbarAction.shortcuts:
              unawaited(showCheatsheetOverlay(context));
            case _ToolbarAction.settings:
              onOpenSettings();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            key: BoardDetailsKeys.open,
            value: (action: _ToolbarAction.details, boardKey: selected),
            enabled: selected != null,
            child: Text(tRead(ref, 'board.details.open')),
          ),
          PopupMenuItem(
            value: (action: _ToolbarAction.shortcuts, boardKey: null),
            child: Text(tRead(ref, 'keys.title')),
          ),
          PopupMenuItem(
            key: const Key('open-settings-btn'),
            value: (action: _ToolbarAction.settings, boardKey: null),
            child: Text(tRead(ref, 'desktop.tab.settings')),
          ),
        ],
      ),
    );
  }
}

class _SearchLauncher extends ConsumerWidget {
  const _SearchLauncher({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final radius = BorderRadius.circular(UpegSizing.radius2);
    final shortcut = shortcutLabel(ref.watch(keyboardPlatformProvider), 'K');
    return Tooltip(
      key: const Key('open-palette-btn'),
      message: t(ref, 'desktop.tab.add_tool_title'),
      child: Semantics(
        button: true,
        label: t(ref, 'workspace.search'),
        hint: shortcut,
        child: ControlFocusRing(
          child: Ink(
            height: 44,
            decoration: BoxDecoration(
              color: tokens.surface2,
              borderRadius: radius,
            ),
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              child: ExcludeSemantics(
                child: LayoutBuilder(
                  builder: (context, box) => box.maxWidth < 115
                      ? Center(
                          child: Icon(
                            Icons.search_rounded,
                            size: 20,
                            color: tokens.fg3,
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                size: 21,
                                color: tokens.fg3,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  t(
                                    ref,
                                    box.maxWidth < 310
                                        ? 'directory.search'
                                        : 'workspace.search',
                                  ),
                                  style: TextStyle(
                                    fontSize: box.maxWidth < 225 ? 13 : 14,
                                    color: tokens.fg2,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (box.maxWidth >= 310 &&
                                  MediaQuery.textScalerOf(context).scale(11) <
                                      18)
                                _Kbd(text: shortcut),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Kbd extends StatelessWidget {
  const _Kbd({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.surface2,
        border: Border.all(color: tokens.line),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: upegMonoFontFamily,
          fontFamilyFallback: upegMonoFontFamilyFallback,
          fontSize: 11,
          color: tokens.fg2,
          height: 1.0,
        ),
      ),
    );
  }
}
