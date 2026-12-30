import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:upeg/src/platform/desktop_window_size.dart';
import 'package:upeg/src/state/window_mode_provider.dart';

typedef ApplyWindowMode = Future<void> Function(WindowMode mode);

/// Applies window geometry at startup and whenever the popup/full mode changes.
class WindowModeApplier extends ConsumerStatefulWidget {
  const WindowModeApplier({
    super.key,
    required this.child,
    this.applyWindowMode,
  });

  final Widget child;
  final ApplyWindowMode? applyWindowMode;

  @override
  ConsumerState<WindowModeApplier> createState() => _WindowModeApplierState();
}

class _WindowModeApplierState extends ConsumerState<WindowModeApplier> {
  WindowMode? _last;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(windowModeProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _last != null) return;
      _last = initial;
      // ignore: discarded_futures — geometry does not block the first frame.
      _applyBestEffort(initial);
    });
  }

  Future<void> _applyBestEffort(WindowMode mode) async {
    try {
      final override = widget.applyWindowMode;
      if (override != null) {
        await override(mode);
      } else {
        await ref.read(desktopWindowSizeProvider).applyMode(mode);
      }
    } on Object catch (error, stack) {
      debugPrint('upeg: applyWindowMode($mode) failed: $error');
      debugPrint(stack.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<WindowMode>(windowModeProvider, (previous, next) {
      if (previous == next || _last == next) return;
      _last = next;
      // ignore: discarded_futures — geometry does not block widget updates.
      _applyBestEffort(next);
    });
    return widget.child;
  }
}
