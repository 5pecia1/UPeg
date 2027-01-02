import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/state/workbench_palette_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/theme/workbench_palette.dart';

const kWorkbenchThemeTriggerKey = Key('workbench-theme-trigger');
const kWorkbenchThemeCloseKey = Key('workbench-theme-close');
const kWorkbenchThemeModeKey = Key('workbench-theme-mode');

class WorkbenchThemePicker extends StatelessWidget {
  const WorkbenchThemePicker({required this.compact, super.key});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) return const _CompactPicker();
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [_PaletteChoices(), SizedBox(width: 8), _ModeButton()],
    );
  }
}

class WorkbenchThemeSettings extends ConsumerWidget {
  const WorkbenchThemeSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        t(ref, 'workbench.theme.label'),
        style: TextStyle(
          fontSize: 13,
          color: context.upeg.fg2,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, constraints) =>
            _PaletteChoices(columns: constraints.maxWidth >= 410 ? 3 : 2),
      ),
    ],
  );
}

class _CompactPicker extends ConsumerStatefulWidget {
  const _CompactPicker();

  @override
  ConsumerState<_CompactPicker> createState() => _CompactPickerState();
}

class _CompactPickerState extends ConsumerState<_CompactPicker> {
  final _anchorFocus = FocusNode(debugLabel: 'workbench palette menu');
  final _controller = MenuController();
  static const _menuWidth = 324.0;

  void _close() {
    _controller.close();
    _anchorFocus.requestFocus();
  }

  @override
  void dispose() {
    _anchorFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final selected = ref.watch(workbenchPaletteProvider);
    final title = t(ref, 'workbench.theme.label');
    final label = t(ref, selected.labelKey);
    final triggerLabel = "${t(ref, 'workbench.theme.change')} · $label";
    final viewportWidth = MediaQuery.sizeOf(context).width;
    return MenuAnchor(
      controller: _controller,
      childFocusNode: _anchorFocus,
      consumeOutsideTap: true,
      alignmentOffset: const Offset(0, 8),
      reservedPadding: const EdgeInsets.all(12),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        backgroundColor: WidgetStatePropertyAll(tokens.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(10),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      menuChildren: [
        CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
          child: SizedBox(
            width: (viewportWidth - 24).clamp(0, _menuWidth).toDouble(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: tokens.fg,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        key: kWorkbenchThemeCloseKey,
                        tooltip: t(ref, 'workbench.theme.close'),
                        onPressed: _close,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _PaletteChoices(
                    columns: 2,
                    autofocus: true,
                    onCommit: _close,
                  ),
                  const SizedBox(height: 9),
                  _ModeButton(expanded: true, onPressed: _close),
                ],
              ),
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 110),
        child: Tooltip(
          message: triggerLabel,
          excludeFromSemantics: true,
          child: TextButton(
            key: kWorkbenchThemeTriggerKey,
            focusNode: _anchorFocus,
            style: _buttonStyle(
              tokens,
              fill: tokens.surface,
              ink: tokens.fg,
              padding: 8,
              height: 34,
            ),
            onPressed: controller.isOpen ? _close : controller.open,
            child: Semantics(
              label: triggerLabel,
              expanded: controller.isOpen,
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PaletteSwatch(palette: selected, size: 17),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 3),
                  const Icon(Icons.keyboard_arrow_down, size: 14),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteChoices extends ConsumerStatefulWidget {
  const _PaletteChoices({this.columns, this.autofocus = false, this.onCommit});

  final int? columns;
  final bool autofocus;
  final VoidCallback? onCommit;

  @override
  ConsumerState<_PaletteChoices> createState() => _PaletteChoicesState();
}

class _PaletteChoicesState extends ConsumerState<_PaletteChoices> {
  final _focusNodes = {
    for (final palette in WorkbenchPalette.values)
      palette: FocusNode(debugLabel: palette.id),
  };

  @override
  void dispose() {
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode _, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final values = WorkbenchPalette.values;
    final index = ref.read(workbenchPaletteProvider).index;
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight ||
      LogicalKeyboardKey.arrowDown => (index + 1) % values.length,
      LogicalKeyboardKey.arrowLeft ||
      LogicalKeyboardKey.arrowUp => (index + values.length - 1) % values.length,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => values.length - 1,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    _choose(values[next]);
    _focusNodes[values[next]]!.requestFocus();
    return KeyEventResult.handled;
  }

  void _choose(WorkbenchPalette palette) =>
      unawaited(ref.read(workbenchPaletteProvider.notifier).select(palette));

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(workbenchPaletteProvider);
    final tokens = context.upeg;
    final columns = widget.columns;
    final choices = [
      for (final palette in WorkbenchPalette.values)
        MergeSemantics(
          child: Semantics(
            checked: palette == selected,
            inMutuallyExclusiveGroup: true,
            child: TextButton(
              key: ValueKey(palette),
              focusNode: _focusNodes[palette]!
                ..skipTraversal = palette != selected,
              autofocus: widget.autofocus && palette == selected,
              style: _buttonStyle(
                tokens,
                height: columns == null ? 38 : 45,
                padding: columns == null ? 8 : 11,
                fill: palette == selected
                    ? tokens.surface
                    : columns == null
                    ? Colors.transparent
                    : tokens.surface2,
                ink: palette == selected ? tokens.fg : tokens.fg2,
                strong: palette == selected,
                outline: columns != null && palette == selected,
              ),
              onPressed: () {
                _choose(palette);
                widget.onCommit?.call();
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PaletteSwatch(palette: palette),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      t(ref, palette.labelKey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _onKeyEvent,
      child: columns == null
          ? Row(mainAxisSize: MainAxisSize.min, spacing: 3, children: choices)
          : Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                for (var index = 0; index < choices.length; index += columns)
                  Row(
                    spacing: 6,
                    children: [
                      for (final choice in choices.skip(index).take(columns))
                        Expanded(child: choice),
                    ],
                  ),
              ],
            ),
    );
  }
}

class _ModeButton extends ConsumerWidget {
  const _ModeButton({this.expanded = false, this.onPressed});

  final bool expanded;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = t(
      ref,
      isDark ? 'workbench.mode.light' : 'workbench.mode.dark',
    );
    final icon = Icon(
      isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
      size: 18,
      semanticLabel: expanded ? null : label,
    );
    final available = ref.watch(
      tweaksProvider.select((value) => value.hasValue),
    );
    final tokens = context.upeg;
    final button = TextButton(
      key: kWorkbenchThemeModeKey,
      style: _buttonStyle(
        tokens,
        height: expanded ? 42 : 38,
        padding: expanded ? 12 : 10,
        fill: Colors.transparent,
        ink: expanded ? tokens.fg : tokens.fg2,
      ),
      onPressed: available
          ? () {
              final current = ref.read(tweaksProvider).value;
              if (current == null) return;
              unawaited(
                ref
                    .read(tweaksProvider.notifier)
                    .save(
                      TweaksDto(
                        theme: isDark ? 'Light' : 'Dark',
                        accent: current.accent,
                        showHoles: current.showHoles,
                        locale: current.locale,
                        localHttpHost: current.localHttpHost,
                        pinHandleStyle: current.pinHandleStyle,
                      ),
                    ),
              );
              onPressed?.call();
            }
          : null,
      child: expanded
          ? Row(
              children: [
                icon,
                const SizedBox(width: 8),
                Flexible(child: Text(label)),
              ],
            )
          : icon,
    );
    return expanded
        ? button
        : Tooltip(message: label, excludeFromSemantics: true, child: button);
  }
}

ButtonStyle _buttonStyle(
  UpegTokens tokens, {
  required double height,
  required double padding,
  required Color fill,
  required Color ink,
  bool strong = false,
  bool outline = false,
}) =>
    TextButton.styleFrom(
      backgroundColor: fill,
      foregroundColor: ink,
      overlayColor: tokens.focusRing.withValues(alpha: 0.10),
      alignment: AlignmentDirectional.centerStart,
      minimumSize: Size(0, height),
      visualDensity: VisualDensity.standard,
      padding: EdgeInsets.symmetric(horizontal: padding),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: TextStyle(
        fontFamily: upegUiFontFamily,
        fontFamilyFallback: upegUiFontFamilyFallback,
        fontSize: 14,
        fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ).copyWith(
      side: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: tokens.focusRing, width: 2);
        }
        if (outline) return BorderSide(color: tokens.focusRing, width: 1.8);
        return BorderSide.none;
      }),
    );

class _PaletteSwatch extends StatelessWidget {
  const _PaletteSwatch({required this.palette, this.size = 20});

  final WorkbenchPalette palette;
  final double size;

  @override
  Widget build(BuildContext context) {
    final swatch = palette.swatch;
    final radius = BorderRadius.circular(size == 20 ? 6 : 5);
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0x1a1a202a)),
          borderRadius: radius,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Column(
            children: [
              _SwatchRow(swatch.topLeft, swatch.topRight),
              _SwatchRow(swatch.bottomLeft, swatch.bottomRight),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwatchRow extends StatelessWidget {
  const _SwatchRow(this.left, this.right);

  final Color left;
  final Color right;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: ColoredBox(color: left)),
        Expanded(child: ColoredBox(color: right)),
      ],
    ),
  );
}
