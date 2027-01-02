/// Inline editable body for a memo notepad pin (`memo.scratch`).
///
/// Renders the active memo as an in-place multiline text field. Editing
/// persists straight through [memosProvider] — there is no activation
/// step (a `Live` pin is always live). Because the field is a real
/// `EditableText`, the board's full key-yield guard
/// (`primaryFocusIsEditableText`) already routes typing here instead of
/// into board shortcuts.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:upeg/src/features/memos/memos_provider.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

/// Widget key for the notepad's text field — lets tests target the memo
/// editor without depending on the tool id.
const Key memoPinFieldKey = Key('memo-pin-field');

class MemoPinBody extends ConsumerStatefulWidget {
  const MemoPinBody({required this.pinKey, super.key});

  final PinKey pinKey;

  @override
  ConsumerState<MemoPinBody> createState() => _MemoPinBodyState();
}

class _MemoPinBodyState extends ConsumerState<MemoPinBody> {
  final TextEditingController _controller = TextEditingController();
  String? _boundKey;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Sync the controller with the active memo when the active key or its
  /// persisted body changes underneath us (e.g. `memo.create` switched
  /// the active memo). Guarded so we do not stomp the caret while the
  /// user is mid-edit of the same entry.
  void _syncController(String activeKey, String body) {
    if (_boundKey == activeKey && _controller.text == body) return;
    if (_boundKey != activeKey) {
      _boundKey = activeKey;
      _controller.text = body;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final activeKey = ref.watch(activeMemoKeyProvider(widget.pinKey));
    final body = ref.watch(
      memosProvider.select((entries) {
        for (final entry in entries) {
          if (entry.key == activeKey) return entry.body;
        }
        return '';
      }),
    );
    _syncController(activeKey, body);

    final lineHeight = MediaQuery.textScalerOf(context).scale(14) * (31 / 14);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        UpegSizing.pinInset,
        8,
        UpegSizing.pinInset,
        12,
      ),
      child: CustomPaint(
        painter: _MemoRules(color: tokens.noteLine, step: lineHeight),
        child: TextField(
          key: memoPinFieldKey,
          controller: _controller,
          maxLines: null,
          expands: true,
          textAlignVertical: TextAlignVertical.top,
          onChanged: (value) =>
              ref.read(memosProvider.notifier).updateBody(activeKey, value),
          style: TextStyle(fontSize: 14, color: tokens.fg, height: 31 / 14),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.zero,
            border: InputBorder.none,
            hintText: t(ref, 'workspace.memo'),
            hintStyle: TextStyle(
              fontSize: 14,
              color: tokens.fg3,
              height: 31 / 14,
            ),
          ),
        ),
      ),
    );
  }
}

class _MemoRules extends CustomPainter {
  const _MemoRules({required this.color, required this.step});
  final Color color;
  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()..color = color;
    if (step <= 0) return;
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
  }

  @override
  bool shouldRepaint(_MemoRules oldDelegate) =>
      oldDelegate.color != color || oldDelegate.step != step;
}
