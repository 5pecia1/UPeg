/// Design tokens for the Flutter GUI surface.
///
/// The board, launcher and tool views share these colors. Widgets read
/// `theme.extension<UpegTokens>()` instead of hard-coding
/// `Color(0xFFXXXXXX)` everywhere.
///
/// Pin-kind accent colours follow `upeg_pegboard_ui::tool_meta::pin_color`
/// — the FRB layer hands the variant string to Dart (e.g. `"Inline"`) and
/// [UpegTokens.pinKindColor] resolves it locally. Out-of-band variants
/// fall back to `accent` so adding a new variant on the Rust side never
/// crashes Flutter — it just shows the default accent until Dart catches
/// up.
library;

import 'package:flutter/material.dart';
import 'package:upeg/src/rust/api/tools.dart' as rust_tools;
import 'package:upeg/src/state/accent.dart';
import 'package:upeg/src/theme/workbench_palette.dart';

const Color _darkContrastText = Colors.black;
const Color _lightContrastText = Colors.white;
const double _contrastLuminanceOffset = 0.05;
const double _lightContrastLuminance = 1;

/// Pick the stronger of the explicit black/white text pair for an accent.
/// Mid-tone accent ramps cannot use one fixed foreground while preserving
/// WCAG contrast across every user-selectable accent.
Color upegHighContrastForeground(Color background) {
  final luminance = background.computeLuminance();
  final darkContrast =
      (luminance + _contrastLuminanceOffset) / _contrastLuminanceOffset;
  final lightContrast =
      (_lightContrastLuminance + _contrastLuminanceOffset) /
      (luminance + _contrastLuminanceOffset);
  return darkContrast >= lightContrast ? _darkContrastText : _lightContrastText;
}

/// Mirror of `enum PinKind` in `upeg-core`. Variant string parsing lives
/// next to the colour table so the FRB → Dart hop never has to grow a
/// dedicated DTO for this one enum.
enum UpegPinKind {
  inline,
  launcher,
  live,
  action,
  embed,
  controlledEmbed,
  chain,
  llm;

  static UpegPinKind? tryParse(String? s) {
    if (s == null) return null;
    final lower = s.toLowerCase();
    for (final v in values) {
      if (v.name == lower) return v;
    }
    return null;
  }

  /// Convert the FRB-generated `PinKindDto` into the local widget-side
  /// enum. Living next to [tryParse] keeps the colour-table neighbours
  /// where Pin/BoardCanvas can find them.
  static UpegPinKind fromDto(rust_tools.PinKindDto kind) {
    switch (kind) {
      case rust_tools.PinKindDto.inline:
        return UpegPinKind.inline;
      case rust_tools.PinKindDto.launcher:
        return UpegPinKind.launcher;
      case rust_tools.PinKindDto.live:
        return UpegPinKind.live;
      case rust_tools.PinKindDto.action:
        return UpegPinKind.action;
      case rust_tools.PinKindDto.embed:
        return UpegPinKind.embed;
      case rust_tools.PinKindDto.controlledEmbed:
        return UpegPinKind.controlledEmbed;
      case rust_tools.PinKindDto.chain:
        return UpegPinKind.chain;
      case rust_tools.PinKindDto.llm:
        return UpegPinKind.llm;
    }
  }

  String get label {
    switch (this) {
      case UpegPinKind.controlledEmbed:
        return 'CONTROLLEDEMBED';
      default:
        return name.toUpperCase();
    }
  }
}

/// Short-form invoker label rendered in the expanded modal's footer.
/// Mirrors `upeg_core::Invoker::label()` — kept in Dart so a new Rust
/// variant rolls in via codegen without forcing every widget to know how
/// to stringify it.
String invokerDtoLabel(rust_tools.InvokerDto invoker) {
  switch (invoker) {
    case rust_tools.InvokerDto.function:
      return 'function';
    case rust_tools.InvokerDto.external_:
      return 'external';
    case rust_tools.InvokerDto.http:
      return 'http';
    case rust_tools.InvokerDto.static_:
      return 'static';
    case rust_tools.InvokerDto.embed:
      return 'embed';
    case rust_tools.InvokerDto.chain:
      return 'chain';
    case rust_tools.InvokerDto.llm:
      return 'llm';
    case rust_tools.InvokerDto.wasm:
      return 'wasm';
  }
}

/// Short-form trigger-source label. Mirrors `upeg_core::Source` so the
/// modal footer reports the tool's real source (`timer`, `manual`,
/// `shortcut`, …) instead of a hardcoded claim. Kept in Dart so a new
/// Rust variant rolls in via codegen without editing every widget.
String sourceDtoLabel(rust_tools.SourceDto source) {
  return switch (source) {
    rust_tools.SourceDto_UserInput() => 'user input',
    rust_tools.SourceDto_Timer(:final intervalMs) => 'timer ${intervalMs}ms',
    rust_tools.SourceDto_Shortcut(:final keys) => 'shortcut $keys',
    rust_tools.SourceDto_Manual() => 'manual',
    rust_tools.SourceDto_Static() => 'static',
  };
}

/// Surface, text, selection and state colors shared across the Flutter app.
@immutable
class UpegTokens extends ThemeExtension<UpegTokens> {
  const UpegTokens({
    required this.bg,
    required this.bg2,
    required this.surface,
    required this.surface2,
    required this.line,
    required this.lineSoft,
    required this.fieldOutline,
    required this.fg,
    required this.fg2,
    required this.fg3,
    required this.fg4,
    required this.accent,
    required this.accent2,
    required this.onAccent,
    required this.warn,
    required this.onWarn,
    required this.pin,
    required this.focusRing,
    required this.hole,
    required this.holeDeep,
    required this.pinInline,
    required this.pinLauncher,
    required this.pinLive,
    required this.pinAction,
    required this.pinEmbed,
    required this.pinControlledEmbed,
    required this.pinChain,
    required this.pinLlm,
    Color? header,
    Color? activeBg,
    Color? activeFg,
    Color? result,
    Color? noteLine,
    this.syntaxKey = const Color(0xff6957a1),
    this.syntaxString = const Color(0xff247345),
    this.syntaxLiteral = const Color(0xff325da6),
    this.syntaxNumber = const Color(0xffae431a),
    this._workbenchPalette,
    this._brightness = Brightness.light,
  }) : header = header ?? surface,
       activeBg = activeBg ?? surface2,
       activeFg = activeFg ?? fg,
       result = result ?? fg,
       noteLine = noteLine ?? line;

  // Surface palette
  final Color bg;
  final Color bg2;
  final Color surface;
  final Color surface2;
  final Color line;
  final Color lineSoft;
  final Color header;
  final Color activeBg;
  final Color activeFg;
  final Color result;
  final Color noteLine;
  final Color syntaxKey;
  final Color syntaxString;
  final Color syntaxLiteral;
  final Color syntaxNumber;
  final WorkbenchPalette? _workbenchPalette;
  final Brightness _brightness;

  /// An editable field must be distinguishable from both its fill and
  /// the surrounding work surface, even before it receives focus.
  final Color fieldOutline;

  // Foreground (text) ramp
  final Color fg;
  final Color fg2;
  final Color fg3;
  final Color fg4;

  // Brand accents
  final Color accent;
  final Color accent2;

  /// Foreground ink painted on accent-filled surfaces (Run button,
  /// selected chips, `ok` badges). Recomputed per accent variant in
  /// [UpegTheme.forAccent] via [onFill] so every accent × brightness
  /// pair clears WCAG AA (>= [minAaContrast]).
  final Color onAccent;
  final Color warn;

  /// Foreground ink painted on warn-filled surfaces (`error` badges,
  /// warning banners). See [onAccent] for the contrast contract.
  final Color onWarn;
  final Color pin;

  /// Keyboard-focus ring ink. Deliberately NOT derived from `accent`
  /// or any per-pin colour override: the ring is painted with an
  /// offset gap against [bg]/[surface], and this token is pinned to
  /// the top of the foreground ramp so the pair always clears the
  /// WCAG 2.x non-text minimum ([minNonTextContrast]) in both themes
  /// regardless of the user's accent choice or `pinColorOverride`.
  final Color focusRing;

  // Pegboard hole decoration
  final Color hole;
  final Color holeDeep;

  // PinKind-specific colours (mirrors `tool_meta::pin_color`).
  final Color pinInline;
  final Color pinLauncher;
  final Color pinLive;
  final Color pinAction;
  final Color pinEmbed;
  final Color pinControlledEmbed;
  final Color pinChain;
  final Color pinLlm;

  /// Derive a card's paper stock from its tool independently of board position.
  UpegTokens forTool(String toolkit, String toolId) {
    final palette = _workbenchPalette ?? WorkbenchPalette.classic;
    final colors = palette.colors(_brightness);
    if (toolkit == 'memo' || toolId.startsWith('memo.')) {
      final note = colors.note;
      return copyWith(
        surface: note.surface,
        surface2: note.surface,
        fg: note.ink,
        fg2: note.muted,
        fg3: note.muted,
        result: note.ink,
        noteLine: note.rule,
        focusRing: note.ink,
        fieldOutline: note.muted,
      );
    }
    if (palette != WorkbenchPalette.paper) return this;
    final stock = paperStockFor(toolkit, toolId, _brightness);
    if (stock == null) return this;
    return copyWith(
      surface: stock.surface,
      surface2: stock.field,
      fg: colors.ink,
      fg2: stock.muted,
      fg3: stock.muted,
      result: colors.result,
      fieldOutline: stock.muted,
      focusRing: colors.ink,
    );
  }

  Color pinKindColor(UpegPinKind? kind) {
    switch (kind) {
      case UpegPinKind.inline:
        return pinInline;
      case UpegPinKind.launcher:
        return pinLauncher;
      case UpegPinKind.live:
        return pinLive;
      case UpegPinKind.action:
        return pinAction;
      case UpegPinKind.embed:
        return pinEmbed;
      case UpegPinKind.controlledEmbed:
        return pinControlledEmbed;
      case UpegPinKind.chain:
        return pinChain;
      case UpegPinKind.llm:
        return pinLlm;
      case null:
        return accent;
    }
  }

  /// WCAG 2.x AA minimum contrast ratio for normal-size text.
  static const double minAaContrast = 4.5;

  /// WCAG 2.x minimum contrast for non-text UI (1.4.11) and large
  /// text (1.4.3). Always-visible status information (status bar
  /// copy, pin footer state) must clear this against its backdrop —
  /// `fg4` does not, so those call sites read `fg3` instead.
  static const double minNonTextContrast = 3.0;

  /// The near-black ink historically painted on accent fills. Kept as
  /// the preferred [onFill] candidate so the bright dark-theme accents
  /// keep their established look — the golden baselines under
  /// `test/goldens/` pin these exact pixels.
  static const Color _darkInk = Color(0xFF07120A);

  /// WCAG 2.x contrast ratio between two opaque colours (1..21).
  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = la >= lb ? la : lb;
    final darker = la >= lb ? lb : la;
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// Foreground ink for an arbitrary opaque fill colour.
  ///
  /// Prefers the brand [_darkInk] when it clears WCAG AA against
  /// [fill]; otherwise falls back to plain black or white — whichever
  /// has more contrast headroom. The fallback is always AA-safe: the
  /// better of black/white never drops below ~4.58:1 for any opaque
  /// sRGB fill.
  static Color onFill(Color fill) {
    if (contrastRatio(fill, _darkInk) >= minAaContrast) return _darkInk;
    return contrastRatio(fill, Colors.black) >=
            contrastRatio(fill, Colors.white)
        ? Colors.black
        : Colors.white;
  }

  /// Colors for the small, fixed-contrast board previews.
  static const navigation = Color(0xFF192941);
  static const navigationActive = Color(0xFF344A69);
  static const onNavigation = Color(0xFFF7FAFF);
  static const navigationMuted = Color(0xFFB8C8DF);
  static const navigationHighlight = Color(0xFFFFC35A);

  static const UpegTokens dark = UpegTokens(
    brightness: Brightness.dark,
    syntaxKey: Color(0xffc9b5fa),
    syntaxString: Color(0xff8dddaf),
    syntaxLiteral: Color(0xff97c2ff),
    syntaxNumber: Color(0xffffaa79),
    bg: Color(0xFF101826),
    bg2: Color(0xFF151F30),
    surface: Color(0xFF1D293C),
    surface2: Color(0xFF142032),
    line: Color(0xFF3A4C65),
    lineSoft: Color(0xFF2E3F55),
    fieldOutline: Color(0xFF70829D),
    fg: Color(0xFFF0F5FC),
    fg2: Color(0xFFD1DCEC),
    fg3: Color(0xFFA4B5CB),
    fg4: Color(0xFF566981),
    accent: Color(0xFF5BD16C),
    accent2: Color(0xFFFFC35A),
    onAccent: _darkInk,
    warn: Color(0xFFFF9887),
    onWarn: _darkInk,
    pin: Color(0xFFFFA176),
    focusRing: Color(0xFFA4CEFF),
    hole: Color(0xFF111B29),
    holeDeep: Color(0xFF07101B),
    pinInline: Color(0xFF68DDC0),
    pinLauncher: Color(0xFFCBB2FF),
    pinLive: Color(0xFFFFC35A),
    pinAction: Color(0xFFFFA176),
    pinEmbed: Color(0xFF94BDFF),
    pinControlledEmbed: Color(0xFF79DCE6),
    pinChain: Color(0xFF9EC4FA),
    pinLlm: Color(0xFFFFABA2),
  );

  static const UpegTokens light = UpegTokens(
    bg: Color(0xFFEFF3F9),
    bg2: Color(0xFFE6EDF6),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF5F8FC),
    line: Color(0xFFCFD9E7),
    lineSoft: Color(0xFFE1E8F1),
    fieldOutline: Color(0xFF74859D),
    fg: Color(0xFF16263C),
    fg2: Color(0xFF354863),
    fg3: Color(0xFF516480),
    fg4: Color(0xFF93A4BA),
    accent: Color(0xFF08745C),
    accent2: Color(0xFF905108),
    onAccent: Colors.white,
    warn: Color(0xFFB73226),
    onWarn: Colors.white,
    pin: Color(0xFFB4441B),
    focusRing: Color(0xFF175CC0),
    hole: Color(0xFFA1ACB0),
    holeDeep: Color(0xFF657680),
    pinInline: Color(0xFF08745C),
    pinLauncher: Color(0xFF7044A7),
    pinLive: Color(0xFF8F5006),
    pinAction: Color(0xFFA6451E),
    pinEmbed: Color(0xFF275DB2),
    pinControlledEmbed: Color(0xFF006F7B),
    pinChain: Color(0xFF4553AA),
    pinLlm: Color(0xFFA33E63),
  );

  @override
  UpegTokens copyWith({
    Color? bg,
    Color? bg2,
    Color? surface,
    Color? surface2,
    Color? line,
    Color? lineSoft,
    Color? fieldOutline,
    Color? fg,
    Color? fg2,
    Color? fg3,
    Color? fg4,
    Color? accent,
    Color? accent2,
    Color? onAccent,
    Color? warn,
    Color? onWarn,
    Color? pin,
    Color? focusRing,
    Color? hole,
    Color? holeDeep,
    Color? pinInline,
    Color? pinLauncher,
    Color? pinLive,
    Color? pinAction,
    Color? pinEmbed,
    Color? pinControlledEmbed,
    Color? pinChain,
    Color? pinLlm,
    Color? header,
    Color? activeBg,
    Color? activeFg,
    Color? result,
    Color? noteLine,
    Color? syntaxKey,
    Color? syntaxString,
    Color? syntaxLiteral,
    Color? syntaxNumber,
    WorkbenchPalette? workbenchPalette,
    Brightness? brightness,
  }) {
    return UpegTokens(
      bg: bg ?? this.bg,
      bg2: bg2 ?? this.bg2,
      surface: surface ?? this.surface,
      surface2: surface2 ?? this.surface2,
      line: line ?? this.line,
      lineSoft: lineSoft ?? this.lineSoft,
      fieldOutline: fieldOutline ?? this.fieldOutline,
      fg: fg ?? this.fg,
      fg2: fg2 ?? this.fg2,
      fg3: fg3 ?? this.fg3,
      fg4: fg4 ?? this.fg4,
      accent: accent ?? this.accent,
      accent2: accent2 ?? this.accent2,
      onAccent: onAccent ?? this.onAccent,
      warn: warn ?? this.warn,
      onWarn: onWarn ?? this.onWarn,
      pin: pin ?? this.pin,
      focusRing: focusRing ?? this.focusRing,
      hole: hole ?? this.hole,
      holeDeep: holeDeep ?? this.holeDeep,
      pinInline: pinInline ?? this.pinInline,
      pinLauncher: pinLauncher ?? this.pinLauncher,
      pinLive: pinLive ?? this.pinLive,
      pinAction: pinAction ?? this.pinAction,
      pinEmbed: pinEmbed ?? this.pinEmbed,
      pinControlledEmbed: pinControlledEmbed ?? this.pinControlledEmbed,
      pinChain: pinChain ?? this.pinChain,
      pinLlm: pinLlm ?? this.pinLlm,
      header: header ?? this.header,
      activeBg: activeBg ?? this.activeBg,
      activeFg: activeFg ?? this.activeFg,
      result: result ?? this.result,
      noteLine: noteLine ?? this.noteLine,
      syntaxKey: syntaxKey ?? this.syntaxKey,
      syntaxString: syntaxString ?? this.syntaxString,
      syntaxLiteral: syntaxLiteral ?? this.syntaxLiteral,
      syntaxNumber: syntaxNumber ?? this.syntaxNumber,
      workbenchPalette: workbenchPalette ?? _workbenchPalette,
      brightness: brightness ?? _brightness,
    );
  }

  @override
  UpegTokens lerp(ThemeExtension<UpegTokens>? other, double t) {
    if (other is! UpegTokens) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return UpegTokens(
      bg: l(bg, other.bg),
      bg2: l(bg2, other.bg2),
      surface: l(surface, other.surface),
      surface2: l(surface2, other.surface2),
      line: l(line, other.line),
      lineSoft: l(lineSoft, other.lineSoft),
      fieldOutline: l(fieldOutline, other.fieldOutline),
      fg: l(fg, other.fg),
      fg2: l(fg2, other.fg2),
      fg3: l(fg3, other.fg3),
      fg4: l(fg4, other.fg4),
      accent: l(accent, other.accent),
      accent2: l(accent2, other.accent2),
      onAccent: l(onAccent, other.onAccent),
      warn: l(warn, other.warn),
      onWarn: l(onWarn, other.onWarn),
      pin: l(pin, other.pin),
      focusRing: l(focusRing, other.focusRing),
      hole: l(hole, other.hole),
      holeDeep: l(holeDeep, other.holeDeep),
      pinInline: l(pinInline, other.pinInline),
      pinLauncher: l(pinLauncher, other.pinLauncher),
      pinLive: l(pinLive, other.pinLive),
      pinAction: l(pinAction, other.pinAction),
      pinEmbed: l(pinEmbed, other.pinEmbed),
      pinControlledEmbed: l(pinControlledEmbed, other.pinControlledEmbed),
      pinChain: l(pinChain, other.pinChain),
      pinLlm: l(pinLlm, other.pinLlm),
      header: l(header, other.header),
      activeBg: l(activeBg, other.activeBg),
      activeFg: l(activeFg, other.activeFg),
      result: l(result, other.result),
      noteLine: l(noteLine, other.noteLine),
      syntaxKey: l(syntaxKey, other.syntaxKey),
      syntaxString: l(syntaxString, other.syntaxString),
      syntaxLiteral: l(syntaxLiteral, other.syntaxLiteral),
      syntaxNumber: l(syntaxNumber, other.syntaxNumber),
      workbenchPalette: t < 0.5 ? _workbenchPalette : other._workbenchPalette,
      brightness: t < 0.5 ? _brightness : other._brightness,
    );
  }
}

/// Convenience getter: pulls [UpegTokens] off the ambient theme.
///
/// Falls back to [UpegTokens.dark] when the extension is missing so
/// widget tests that don't install the theme still render meaningful
/// colours. Production callers always go through [UpegTheme.themeData].
extension UpegTokensX on BuildContext {
  UpegTokens get upeg =>
      Theme.of(this).extension<UpegTokens>() ?? UpegTokens.dark;
}

/// Spacing scale + radii + font sizes for the Flutter GUI.
/// Kept as compile-time constants rather than a theme extension because
/// they don't vary by theme mode.
class UpegSizing {
  const UpegSizing._();

  /// Pegboard column width. Paired with the fixed `BOARD_COLS` column
  /// count (`upeg_core::BOARD_COLS`) to size the grid; this Dart constant
  /// is the source of truth for the pixel value, there is no Rust-side
  /// mirror.
  static const double pinCellWidth = 198;

  /// Pegboard row height for a 1-unit pin.
  static const double pinCellHeight = 118;

  /// Spacing between pin cells.
  static const double pinGap = 21;

  /// Tab bar height.
  static const double tabBarHeight = 112;

  /// Tag chip strip height.
  static const double tagRowHeight = 50;

  /// Status bar height (fixed bottom).
  static const double statusBarHeight = 32;

  /// Pegboard outer padding.
  static const double pegboardPadding = 24;

  /// Horizontal inset shared by the contents of a pin.
  static const double pinInset = 18;

  /// Compact controls, fields and panel corners.
  static const double radius1 = 6;
  static const double radius2 = 8;
  static const double radius3 = 12;

  /// Pin internal padding.
  static const EdgeInsets pinHeaderPadding = EdgeInsets.symmetric(
    horizontal: 8,
    vertical: 6,
  );
  static const EdgeInsets pinBodyPadding = EdgeInsets.all(10);
  static const EdgeInsets pinFooterPadding = EdgeInsets.symmetric(
    horizontal: 8,
    vertical: 4,
  );
}

/// UI copy stays proportional in both languages. Keep the mono families
/// available for code, key names and machine-readable tool output.
const String upegUiFontFamily = 'SUIT';
const List<String> upegUiFontFamilyFallback = ['D2Coding', 'sans-serif'];

/// Monospace family preference — JetBrains Mono first, then the bundled
/// D2Coding for Hangul glyphs (JetBrains Mono has none), then OS
/// fallbacks. Both families ship as assets (see pubspec.yaml `fonts:`).
const List<String> upegMonoFontFamilyFallback = [
  'D2Coding',
  'SF Mono',
  'Menlo',
  'Consolas',
  'monospace',
];
const String upegMonoFontFamily = 'JetBrainsMono';

/// Builds the [ThemeData] the app installs at root, wiring [UpegTokens]
/// into both Material primitives (so `Theme.of` colour properties stay
/// usable) and the [ThemeExtension] graph.
///
/// [forWorkbench] combines a saved board palette, brightness and action
/// accent. [forAccent] also supports surfaces that do not select a palette.
class UpegTheme {
  const UpegTheme._();

  static ThemeData forWorkbench(
    WorkbenchPalette palette, {
    required Accent accent,
    required Brightness brightness,
  }) {
    final base = brightness == Brightness.dark
        ? UpegTokens.dark
        : UpegTokens.light;
    final colors = palette.colors(brightness);
    final usePaletteAction = accent == kDefaultAccent;
    final action = usePaletteAction
        ? colors.action
        : accentPaletteColor(accent, brightness);
    return _build(
      base.copyWith(
        workbenchPalette: palette,
        bg: colors.canvas,
        bg2: colors.field,
        surface: colors.face,
        surface2: colors.field,
        header: colors.header,
        line: colors.line,
        lineSoft: Color.lerp(colors.line, colors.face, 0.45),
        fieldOutline: colors.muted,
        fg: colors.ink,
        fg2: colors.secondary,
        fg3: colors.muted,
        fg4: Color.lerp(colors.muted, colors.face, 0.45),
        accent: action,
        onAccent: usePaletteAction
            ? colors.onAction
            : UpegTokens.onFill(action),
        warn: colors.warning,
        onWarn: UpegTokens.onFill(colors.warning),
        activeBg: colors.activeBackground,
        activeFg: colors.activeForeground,
        focusRing: colors.focus,
        result: colors.result,
        noteLine: colors.note.rule,
        hole: colors.hole,
        holeDeep: colors.holeDeep,
        syntaxKey: colors.syntax.key,
        syntaxString: colors.syntax.string,
        syntaxLiteral: colors.syntax.literal,
        syntaxNumber: colors.syntax.number,
      ),
      brightness,
    );
  }

  /// Build the [ThemeData] for the given accent + brightness. The
  /// accent variant resolves to a per-brightness sRGB colour via
  /// [accentPaletteColor]; the rest of the token bag inherits from
  /// [UpegTokens.dark] / [UpegTokens.light] respectively.
  static ThemeData forAccent(Accent accent, {required Brightness brightness}) {
    final base = brightness == Brightness.dark
        ? UpegTokens.dark
        : UpegTokens.light;
    final accentColor = accentPaletteColor(accent, brightness);
    final tokens = base.copyWith(
      accent: accentColor,
      onAccent: UpegTokens.onFill(accentColor),
    );
    return _build(tokens, brightness);
  }

  /// Test-only convenience: dark theme with the Green accent. Mirrors
  /// the pre-batch hardcoded palette so widget tests that pinned the
  /// historical token bag keep painting the same colours. Production
  /// must always go through [forAccent] driven by `accentProvider`.
  @visibleForTesting
  static ThemeData darkTheme() =>
      forAccent(Accent.green, brightness: Brightness.dark);

  /// Test-only convenience: light theme with the Green accent. See
  /// [darkTheme] for the rationale.
  @visibleForTesting
  static ThemeData lightTheme() =>
      forAccent(Accent.green, brightness: Brightness.light);

  /// Bright swatches on dark surfaces, darker inks on light surfaces.
  /// These colors are also used by text actions, not just filled buttons.
  static Color accentPaletteColor(Accent accent, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch (accent) {
      Accent.green => dark ? UpegTokens.dark.accent : UpegTokens.light.accent,
      Accent.amber => dark ? const Color(0xFFE9B541) : const Color(0xFF905108),
      Accent.cyan => dark ? const Color(0xFF5BC5D1) : const Color(0xFF056982),
      Accent.pink => dark ? const Color(0xFFE58FA1) : const Color(0xFFA83160),
    };
  }

  static ThemeData _build(UpegTokens t, Brightness brightness) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(UpegSizing.radius2),
    );
    final panel = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(UpegSizing.radius3),
    );
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(UpegSizing.radius2),
      borderSide: BorderSide(color: t.fieldOutline),
    );
    final scheme = ColorScheme(
      brightness: brightness,
      primary: t.accent,
      onPrimary: t.onAccent,
      primaryContainer: Color.alphaBlend(
        t.accent.withValues(alpha: 0.11),
        t.surface,
      ),
      onPrimaryContainer: t.fg,
      secondary: t.accent2,
      onSecondary: upegHighContrastForeground(t.accent2),
      secondaryContainer: t.bg2,
      onSecondaryContainer: t.fg,
      surface: t.surface,
      onSurface: t.fg,
      onSurfaceVariant: t.fg2,
      surfaceTint: Colors.transparent,
      surfaceContainerLow: t.bg,
      surfaceContainer: t.surface,
      surfaceContainerHigh: t.bg2,
      surfaceContainerHighest: t.surface2,
      outline: t.fg3,
      outlineVariant: t.line,
      error: t.warn,
      onError: t.onWarn,
    );
    return ThemeData(
      brightness: brightness,
      useMaterial3: true,
      extensions: <ThemeExtension<dynamic>>[t],
      colorScheme: scheme,
      scaffoldBackgroundColor: t.bg,
      canvasColor: t.surface,
      dividerColor: t.line,
      disabledColor: t.fg4,
      hoverColor: t.accent.withValues(alpha: 0.07),
      focusColor: t.focusRing.withValues(alpha: 0.15),
      iconTheme: IconThemeData(color: t.fg2, size: 18),
      fontFamily: upegUiFontFamily,
      fontFamilyFallback: upegUiFontFamilyFallback,
      textTheme: _buildTextTheme(t),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: t.accent,
        selectionColor: t.accent.withValues(alpha: 0.25),
        selectionHandleColor: t.accent,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: shape),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: shape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape,
          side: BorderSide(color: t.line),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        border: field,
        hintStyle: TextStyle(color: t.fg3),
        labelStyle: TextStyle(color: t.fg2),
        prefixIconColor: t.fg3,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.surface,
        shape: panel,
        elevation: 8,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: t.surface,
        shape: panel,
        elevation: 6,
      ),
      tooltipTheme: TooltipThemeData(
        textStyle: TextStyle(
          fontFamily: upegUiFontFamily,
          fontFamilyFallback: upegUiFontFamilyFallback,
          fontSize: 13,
          color: t.surface,
        ),
        decoration: BoxDecoration(
          color: t.fg,
          borderRadius: BorderRadius.circular(UpegSizing.radius1),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: t.fg,
        contentTextStyle: TextStyle(
          fontFamily: upegUiFontFamily,
          fontFamilyFallback: upegUiFontFamilyFallback,
          color: t.surface,
          fontSize: 14,
        ),
        actionTextColor: brightness == Brightness.light
            ? UpegTokens.navigationHighlight
            : t.accent,
        behavior: SnackBarBehavior.floating,
        shape: shape,
      ),
      scrollbarTheme: ScrollbarThemeData(
        radius: const Radius.circular(6),
        thickness: const WidgetStatePropertyAll(7),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => t.fg3.withValues(
            alpha:
                states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.dragged)
                ? 0.78
                : 0.44,
          ),
        ),
        trackColor: const WidgetStatePropertyAll(Colors.transparent),
        trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }

  static TextTheme _buildTextTheme(UpegTokens t) {
    TextStyle style(Color ink, double size, FontWeight weight, double height) =>
        TextStyle(
          color: ink,
          fontSize: size,
          fontWeight: weight,
          height: height,
          letterSpacing: 0,
        );
    return TextTheme(
      bodyLarge: style(t.fg, 16, FontWeight.w400, 1.5),
      bodyMedium: style(t.fg2, 14, FontWeight.w400, 1.4),
      bodySmall: style(t.fg3, 12, FontWeight.w400, 1.4),
      labelLarge: style(t.fg, 14, FontWeight.w600, 1.3),
      labelMedium: style(t.fg2, 13, FontWeight.w600, 1.3),
      labelSmall: style(t.fg3, 12, FontWeight.w600, 1.3),
      titleLarge: style(t.fg, 20, FontWeight.w700, 1.25),
      titleMedium: style(t.fg, 16, FontWeight.w700, 1.3),
      titleSmall: style(t.fg, 14, FontWeight.w700, 1.3),
      headlineSmall: style(t.fg, 24, FontWeight.w700, 1.25),
    );
  }
}
