import 'package:flutter/widgets.dart';
import 'package:upeg/src/platform/web_tool_home.dart';

/// Signals only after the requested initial web route has painted.
class WebToolReady extends StatefulWidget {
  const WebToolReady({
    required this.enabled,
    required this.child,
    this.onReady = signalWebToolReady,
    super.key,
  });

  final bool enabled;
  final Widget child;
  final VoidCallback onReady;

  @override
  State<WebToolReady> createState() => _WebToolReadyState();
}

class _WebToolReadyState extends State<WebToolReady> {
  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReady();
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
