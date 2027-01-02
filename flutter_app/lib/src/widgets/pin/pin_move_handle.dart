import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/pin/pin_keys.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';

typedef PinMoveHandlePainter = PegMountPainter;

/// A full-size grip on the actual board mount, independent from the editor.
class PinMoveHandle extends ConsumerStatefulWidget {
  const PinMoveHandle({
    required this.tokens,
    this.capColor,
    this.face,
    this.active = false,
    super.key,
  });

  final UpegTokens tokens;
  final Color? capColor;
  final Color? face;
  final bool active;

  @override
  ConsumerState<PinMoveHandle> createState() => _PinMoveHandleState();
}

class _PinMoveHandleState extends ConsumerState<PinMoveHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dots = ref.watch(pinHandleStyleProvider) == PinHandleStyleDto.dots;
    final active = widget.active || ref.watch(boardEditingProvider) || _hovered;
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: t(ref, 'pin.move'),
        child: SizedBox(
          width: PegMountMetrics.width,
          height: PegMountMetrics.height,
          child: dots
              ? Stack(
                  alignment: Alignment.center,
                  children: [
                    PegMount(
                      face: widget.face ?? widget.tokens.surface,
                      showCap: false,
                    ),
                    Icon(
                      Icons.drag_indicator,
                      key: pinMoveHandleKey,
                      size: 18,
                      color: active
                          ? widget.tokens.activeFg
                          : widget.tokens.fg3,
                    ),
                  ],
                )
              : PegMount(
                  face: widget.face ?? widget.tokens.surface,
                  active: active,
                  color: widget.capColor,
                  key: pinHeaderPegConnectorKey,
                  paintKey: pinMoveHandleKey,
                ),
        ),
      ),
    );
  }
}
