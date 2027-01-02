part of '../board_page.dart';

/// Search and directory routes can activate a tool or take the user back to
/// a particular saved instance. Revealing a pin must never execute it.
extension _ToolNavigation on _BoardPageState {
  void _revealBoardPin(PinKey key) {
    if (ref.read(currentBoardKeyProvider) != key.$1) return;
    final isFiltered = ref.read(selectedTagProvider) is! TagAll;
    if (isFiltered &&
        !visiblePlacementsForKeyboard(
          ref,
        ).any((placement) => placement.pinId == key.$2.value)) {
      ref.read(selectedTagProvider.notifier).clear();
    }
    _gridFocus.requestFocus();
    ref.read(focusedPinProvider.notifier).focus(key.$2, revealAgain: true);
  }

  Future<void> _openInitialWebOverlay() async {
    final entry = widget.initialWebTool;
    if (entry != null) {
      final semantics = kIsWeb
          ? SemanticsBinding.instance.ensureSemantics()
          : null;
      try {
        await _openPublishedTool(entry);
      } finally {
        semantics?.dispose();
        if (mounted) replaceWebToolLocationWithHome();
      }
      return;
    }

    if (_directoryOpen) return;
    try {
      await _openToolDirectory();
    } finally {
      if (mounted) replaceWebToolLocationWithHome();
    }
  }

  Future<void> _openToolDirectory() async {
    PinKey? reveal;
    if (_directoryOpen) return;
    _directoryOpen = true;
    final semantics = kIsWeb
        ? SemanticsBinding.instance.ensureSemantics()
        : null;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ToolDirectoryPage(
            onOpenTool: _openDirectoryTool,
            onRevealPin: (pin) => reveal = pin,
          ),
        ),
      );
    } finally {
      semantics?.dispose();
      _directoryOpen = false;
    }
    if (mounted && reveal != null) _revealBoardPin(reveal!);
  }

  Future<void> _openDirectoryTool(String id) async {
    if (kIsWeb) {
      final entry = publicToolById(id);
      if (entry != null) await _openPublishedTool(entry);
      return;
    }

    final toolId = ToolId.parse(id);
    final activation = ref.read(pinActivationProvider)(
      toolId: toolId,
      argsJson: ToolArgs.emptyJson,
    );
    await _dispatchActivation(activation, fromDirectory: true);
  }

  Future<void> _openPublishedTool(WebToolEntry entry) async {
    final toolId = ToolId.tryParse(entry.id);
    final hostHint = entry.requiresHost
        ? tRead(ref, 'surface.unsupported.attach_hint')
        : null;
    String message =
        hostHint != null && !ref.read(hostAttachConfigProvider).isConfigured
        ? hostHint
        : tRead(ref, 'common.unknown_tool', {'tool_id': entry.id});
    if (toolId != null) {
      try {
        final result = await openExpandedModalForToolId(
          context,
          ref,
          toolId,
          webEntry: entry,
          hostHint: hostHint,
        );
        if (result is ExpandedModalOpened) return;
      } on Exception catch (error) {
        if (!mounted) return;
        message =
            hostHint != null && !ref.read(hostAttachConfigProvider).isConfigured
            ? hostHint
            : tRead(ref, 'popup.catalogue_failed', {'msg': '$error'});
      }
    }
    if (!mounted) return;
    signalWebToolError();
    await pushPublishedToolSurface(
      context,
      entry,
      () => DialogRoute<void>(
        context: context,
        animationStyle: AnimationStyle.noAnimation,
        builder: (context) => AlertDialog(
          title: Text(entry.title),
          content: Text(
            [
              if (entry.description.isNotEmpty) entry.description,
              message,
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tRead(ref, 'modal.header.close')),
            ),
          ],
        ),
      ),
    );
  }

  void _onPaletteHit(PaletteHit hit, PinKey? pinKey) {
    final activation = ref.read(pinActivationProvider)(
      toolId: ToolId.parse(hit.id),
      argsJson: ToolArgs.emptyJson,
    );
    if (pinKey != null) {
      // Route-opening choices keep the invoking control as their return
      // focus. A pin that stays on this board is itself the destination.
      final staysOnBoard =
          activation is! PinActivationDto_OpenModal &&
          pinKey.$1 == ref.read(currentBoardKeyProvider) &&
          visiblePlacementsForKeyboard(
            ref,
          ).any((placement) => placement.pinId == pinKey.$2.value);
      if (staysOnBoard) _gridFocus.requestFocus();
      ref
          .read(focusedPinProvider.notifier)
          .focus(pinKey.$2, revealAgain: staysOnBoard);
    }
    unawaited(_dispatchActivation(activation, pinKey: pinKey));
  }

  Future<void> _openPalette() async {
    final invoker = FocusManager.instance.primaryFocus;
    PinKey? reveal;
    (PaletteHit, PinKey?)? selected;
    await showPaletteOverlay(
      context,
      onRevealPin: (pin) => reveal = pin,
      onPick: (hit, pinKey) => selected = (hit, pinKey),
    );
    if (!mounted) return;
    // Restore focus before opening a selected tool's route; its own focus
    // scope will then remember the original search or grid control.
    if (invoker?.context != null) invoker!.requestFocus();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (reveal != null) _revealBoardPin(reveal!);
    if (selected case (final hit, final pinKey)) _onPaletteHit(hit, pinKey);
  }
}
