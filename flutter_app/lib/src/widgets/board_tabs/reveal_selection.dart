import 'package:flutter/widgets.dart';

/// Keep the selected tab in view after a restore or keyboard navigation.
class RevealSelection extends StatefulWidget {
  const RevealSelection({
    required this.selected,
    required this.child,
    super.key,
  });

  final bool selected;
  final Widget child;

  @override
  State<RevealSelection> createState() => _RevealSelectionState();
}

class _RevealSelectionState extends State<RevealSelection> {
  @override
  void initState() {
    super.initState();
    if (widget.selected) _reveal();
  }

  @override
  void didUpdateWidget(RevealSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.selected) return;
      Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
