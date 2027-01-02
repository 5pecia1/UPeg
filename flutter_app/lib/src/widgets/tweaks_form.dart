/// Settings panel body.
///
/// Layout contract:
///   * Section headers in uppercase fg-3,
///   * Radio rows render their options as segmented "gh" buttons —
///     the active option uses the `.gh.primary` accent fill,
///   * Toggle rows use a single ghost button that flips between
///     `on` / `off`,
///   * Backup row is a pair of ghost buttons.
///
/// Persistence still flows through `tweaksProvider`. Each radio /
/// toggle change writes immediately (live theme apply) so the user
/// doesn't have to press a Save button.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/rust/api/keyboard.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/state/accent.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/state/workbench_palette_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/backup_section.dart';
import 'package:upeg/src/widgets/diagnostics_section.dart';
import 'package:upeg/src/widgets/host_attach_section.dart';
import 'package:upeg/src/widgets/project_context_section.dart';
import 'package:upeg/src/widgets/workbench_theme_picker.dart';

/// Externally-stable handles for the "Local HTTP host" row. Tests grip
/// these instead of the localized copy, so a catalog edit never
/// cascades into the test suite.
const String kLocalHttpHostToggleKeyName = 'tweaks-local-http-host-toggle';
const Key kLocalHttpHostToggleKey = Key(kLocalHttpHostToggleKeyName);
const Key kLocalHttpHostHelpKey = Key('tweaks-local-http-host-help');
const String kPinHandleStyleRadioKeyName = 'tweaks-pin-handle-style-radio';

class TweaksForm extends ConsumerWidget {
  const TweaksForm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<TweaksDto> persisted = ref.watch(tweaksProvider);
    return persisted.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        key: const Key('tweaks-form-error'),
        child: Text(
          t(ref, 'settings.load_failed', {'msg': '$err'}),
          style: TextStyle(color: context.upeg.warn),
        ),
      ),
      data: (loaded) => _TweaksFormBody(current: loaded),
    );
  }
}

class _TweaksFormBody extends ConsumerWidget {
  const _TweaksFormBody({required this._current});

  final TweaksDto _current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> apply(TweaksDto next) =>
        ref.read(tweaksProvider.notifier).save(next);

    final isWeb = ref.watch(isWasmRuntimeProvider);
    final accents = ref.watch(supportedAccentsProvider)();
    final themes = ref.watch(supportedThemesProvider)();
    final locales = ref.watch(supportedLocalesProvider)();
    final brightness = Theme.of(context).brightness;
    final paletteAction = ref
        .watch(workbenchPaletteProvider)
        .colors(brightness)
        .action;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(
          label: t(ref, 'settings.section.theme').toUpperCase(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WorkbenchThemeSettings(),
              Divider(height: 18, color: context.upeg.lineSoft),
              _RadioRow(
                label: t(ref, 'settings.radio.mode'),
                value: _current.theme,
                options: themes,
                optionLabels: {
                  'Light': _optionLabel(ref, 'settings.theme.light', 'Light'),
                  'Dark': _optionLabel(ref, 'settings.theme.dark', 'Dark'),
                  if (themes.contains('System'))
                    'System': _optionLabel(
                      ref,
                      'settings.theme.system',
                      'System',
                    ),
                },
                keyName: 'tweaks-theme-radio',
                onChanged: (v) => apply(_copyWith(_current, theme: v)),
              ),
              Divider(height: 18, color: context.upeg.lineSoft),
              _RadioRow(
                label: t(ref, 'settings.radio.accent'),
                value: _current.accent,
                options: accents,
                optionLabels: {
                  kDefaultAccent.frbName: _optionLabel(
                    ref,
                    'workbench.default_accent',
                    'Default',
                  ),
                  'Amber': _optionLabel(ref, 'settings.accent.amber', 'Amber'),
                  'Cyan': _optionLabel(ref, 'settings.accent.cyan', 'Cyan'),
                  'Pink': _optionLabel(ref, 'settings.accent.pink', 'Pink'),
                },
                optionSwatches: {
                  for (final option in accents)
                    option: option == kDefaultAccent.frbName
                        ? paletteAction
                        : UpegTheme.accentPaletteColor(
                            Accent.fromFrb(option),
                            brightness,
                          ),
                },
                keyName: 'tweaks-accent-radio',
                onChanged: (v) => apply(_copyWith(_current, accent: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Section(
          label: t(ref, 'settings.section.layout').toUpperCase(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _RadioRow(
                label: t(ref, 'settings.radio.pin_handle'),
                value: _current.pinHandleStyle.name,
                options: PinHandleStyleDto.values
                    .map((style) => style.name)
                    .toList(growable: false),
                optionLabels: {
                  'peg': t(ref, 'settings.pin_handle.peg'),
                  'dots': t(ref, 'settings.pin_handle.dots'),
                },
                keyName: kPinHandleStyleRadioKeyName,
                onChanged: (v) => apply(
                  _copyWith(
                    _current,
                    pinHandleStyle: PinHandleStyleDto.values.firstWhere(
                      (style) => style.name == v,
                    ),
                  ),
                ),
              ),
              Divider(height: 18, color: context.upeg.lineSoft),
              _ToggleRow(
                label: t(ref, 'settings.toggle.peg_holes'),
                onLabel: t(ref, 'settings.toggle.on'),
                offLabel: t(ref, 'settings.toggle.off'),
                value: _current.showHoles,
                keyName: 'tweaks-show-holes-toggle',
                onChanged: (v) => apply(_copyWith(_current, showHoles: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Section(
          label: t(ref, 'settings.section.language').toUpperCase(),
          child: _RadioRow(
            label: t(ref, 'settings.radio.locale'),
            value: _current.locale,
            options: locales,
            optionLabels: {
              'En': t(ref, 'workspace.english'),
              'Ko': t(ref, 'workspace.korean'),
            },
            keyName: 'tweaks-locale-radio',
            onChanged: (v) => apply(_copyWith(_current, locale: v)),
          ),
        ),
        const SizedBox(height: 14),
        Material(
          color: Colors.transparent,
          child: ExpansionTile(
            key: const Key('settings-work-environment'),
            maintainState: true,
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            title: Text(t(ref, 'settings.section.work_environment')),
            children: [
              if (!isWeb) ...[
                _Section(
                  label: t(ref, 'settings.section.project').toUpperCase(),
                  child: const ProjectContextSection(),
                ),
                const SizedBox(height: 14),
              ],
              _Section(
                label: t(ref, 'settings.section.diagnostics').toUpperCase(),
                child: const DiagnosticsSection(),
              ),
              const SizedBox(height: 14),
              // The whole host control plane is one switch: ON makes this app
              // the local HTTP host at next boot, OFF leaves it a pure client
              // that attaches to whatever host is already running. Nothing to
              // poll — the preference is the state.
              if (!isWeb) ...[
                _Section(
                  label: t(ref, 'settings.section.host').toUpperCase(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _ToggleRow(
                        label: t(ref, 'settings.toggle.local_http_host'),
                        onLabel: t(ref, 'settings.toggle.on'),
                        offLabel: t(ref, 'settings.toggle.off'),
                        value: _current.localHttpHost,
                        keyName: kLocalHttpHostToggleKeyName,
                        onChanged: (v) =>
                            apply(_copyWith(_current, localHttpHost: v)),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        key: kLocalHttpHostHelpKey,
                        t(ref, 'settings.toggle.local_http_host_help'),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: context.upeg.fg3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              _Section(
                label: t(ref, 'settings.section.backup').toUpperCase(),
                child: const BackupSection(),
              ),
              const SizedBox(height: 14),
              _Section(
                label: t(ref, 'settings.section.host_attach').toUpperCase(),
                child: const HostAttachSection(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            color: tokens.fg,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        child,
      ],
    );
  }
}

class _RadioRow extends ConsumerStatefulWidget {
  const _RadioRow({
    required this.label,
    required this.value,
    required this.options,
    required this.keyName,
    required this.onChanged,
    this.optionLabels = const {},
    this.optionSwatches = const {},
  });

  final String label;
  final String value;
  final List<String> options;
  final String keyName;
  final ValueChanged<String> onChanged;
  final Map<String, String> optionLabels;
  final Map<String, Color> optionSwatches;

  @override
  ConsumerState<_RadioRow> createState() => _RadioRowState();
}

class _RadioRowState extends ConsumerState<_RadioRow> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: widget.keyName);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final cmd = resolveKeyboardCommand(
      ref,
      event,
      scope: KeyboardScopeDto.settings,
    );
    if (cmd is! KeyboardCommandDto_Move) return KeyEventResult.ignored;
    return switch (cmd.direction) {
      DirectionDto.right => _moveSelection(forward: true),
      DirectionDto.left => _moveSelection(forward: false),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _moveSelection({required bool forward}) {
    final options = widget.options;
    if (options.isEmpty) {
      return KeyEventResult.ignored;
    }
    final current = options.indexOf(widget.value);
    final base = current == -1 ? 0 : current;
    final delta = forward ? 1 : -1;
    final next = options[(base + delta + options.length) % options.length];
    if (next != widget.value) {
      widget.onChanged(next);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    return Focus(
      focusNode: _focusNode,
      descendantsAreFocusable: false,
      descendantsAreTraversable: false,
      onFocusChange: (_) => setState(() {}),
      onKeyEvent: _onKeyEvent,
      child: DecoratedBox(
        key: Key('${widget.keyName}-focus'),
        decoration: BoxDecoration(
          border: Border.all(
            color: _focusNode.hasPrimaryFocus
                ? tokens.focusRing
                : Colors.transparent,
            width: _focusNode.hasPrimaryFocus ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(UpegSizing.radius1),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 420;
            final label = Text(
              widget.label,
              style: TextStyle(
                color: tokens.fg2,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            );
            final options = Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final option in widget.options)
                  _OptionChip(
                    key: Key('${widget.keyName}-$option'),
                    label: widget.optionLabels[option] ?? option,
                    selected: option == widget.value,
                    swatchColor: widget.optionSwatches[option],
                    swatchKey: 'tweaks-accent-swatch-$option',
                    onTap: () => widget.onChanged(option),
                  ),
              ],
            );
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: compact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [label, const SizedBox(height: 6), options],
                    )
                  : Row(
                      children: [
                        SizedBox(width: 92, child: label),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: options,
                          ),
                        ),
                      ],
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _ToggleRow extends ConsumerStatefulWidget {
  const _ToggleRow({
    required this.label,
    required this.onLabel,
    required this.offLabel,
    required this.value,
    required this.keyName,
    required this.onChanged,
  });

  final String label;
  final String onLabel;
  final String offLabel;
  final bool value;
  final String keyName;
  final ValueChanged<bool> onChanged;

  @override
  ConsumerState<_ToggleRow> createState() => _ToggleRowState();
}

class _ToggleRowState extends ConsumerState<_ToggleRow> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: widget.keyName);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final cmd = resolveKeyboardCommand(
      ref,
      event,
      scope: KeyboardScopeDto.settings,
    );
    if (cmd is! KeyboardCommandDto_Move) return KeyEventResult.ignored;
    return switch (cmd.direction) {
      DirectionDto.left => _toggle(),
      DirectionDto.right => _toggle(),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _toggle() {
    widget.onChanged(!widget.value);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    return Focus(
      focusNode: _focusNode,
      descendantsAreFocusable: false,
      descendantsAreTraversable: false,
      onFocusChange: (_) => setState(() {}),
      onKeyEvent: _onKeyEvent,
      child: DecoratedBox(
        key: Key('${widget.keyName}-focus'),
        decoration: BoxDecoration(
          border: Border.all(
            color: _focusNode.hasPrimaryFocus
                ? tokens.focusRing
                : Colors.transparent,
            width: _focusNode.hasPrimaryFocus ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(UpegSizing.radius1),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    color: tokens.fg2,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _OptionChip(
                key: Key(widget.keyName),
                label: widget.value ? widget.onLabel : widget.offLabel,
                selected: widget.value,
                onTap: () => widget.onChanged(!widget.value),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.swatchColor,
    this.swatchKey,
    super.key,
  });

  final String label;
  final bool selected;
  final Color? swatchColor;
  final String? swatchKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final borderColor = selected ? tokens.accent : tokens.line;
    final bgColor = selected ? tokens.accent : tokens.surface;
    final fgColor = selected ? tokens.onAccent : tokens.fg2;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(UpegSizing.radius1),
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: bgColor,
              border: Border.all(color: borderColor),
              borderRadius: BorderRadius.circular(UpegSizing.radius1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (swatchColor case final color?) ...[
                  Container(
                    key: swatchKey == null ? null : Key(swatchKey!),
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: color,
                      border: Border.all(
                        color: selected ? tokens.onAccent : tokens.line,
                      ),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    softWrap: true,
                    style: TextStyle(
                      fontSize: 13,
                      color: fgColor,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

TweaksDto _copyWith(
  TweaksDto src, {
  String? theme,
  String? accent,
  String? locale,
  bool? showHoles,
  bool? localHttpHost,
  PinHandleStyleDto? pinHandleStyle,
}) {
  return TweaksDto(
    theme: theme ?? src.theme,
    accent: accent ?? src.accent,
    showHoles: showHoles ?? src.showHoles,
    locale: locale ?? src.locale,
    localHttpHost: localHttpHost ?? src.localHttpHost,
    pinHandleStyle: pinHandleStyle ?? src.pinHandleStyle,
  );
}

String _optionLabel(WidgetRef ref, String key, String fallback) {
  final translated = t(ref, key);
  return translated == key ? fallback : translated;
}
