import 'package:flutter/material.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

/// Outline an existing keyboard-focusable control without adding a tab stop.
class ControlFocusRing extends StatefulWidget {
  const ControlFocusRing({required this.child, super.key});

  final Widget child;

  @override
  State<ControlFocusRing> createState() => _ControlFocusRingState();
}

class _ControlFocusRingState extends State<ControlFocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(
            color: _focused ? context.upeg.focusRing : Colors.transparent,
            width: 2,
          ),
          borderRadius: BorderRadius.circular(UpegSizing.radius1),
        ),
        child: widget.child,
      ),
    );
  }
}
