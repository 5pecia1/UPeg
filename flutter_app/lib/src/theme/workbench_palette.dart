import 'package:flutter/material.dart';

part 'workbench_palette_colors.dart';

/// The ID of each built-in palette is saved in application preferences.
enum WorkbenchPalette {
  soda('soda', 0xb6d7ff, 0x2061dc, 0xfff19c),
  citrus('citrus', 0xffda87, 0xef781d, 0x176557),
  mint('mint', 0x8ce5cc, 0x008a78, 0xffdab5),
  berry('berry', 0xcbb8ff, 0x7242da, 0xffb5d7),
  paper('paper', 0x9ed9ff, 0xef98bb, 0xffda65, 0x7fd7b0),
  classic('classic', 0xdce0da, 0x4c5a52, 0xfff3b5);

  const WorkbenchPalette(
    this.id,
    this._first,
    this._second,
    this._third, [
    this._fourth,
  ]);

  final String id;
  final int _first;
  final int _second;
  final int _third;
  final int? _fourth;

  static const fallback = soda;

  static WorkbenchPalette fromId(String? id) =>
      values.firstWhere((palette) => palette.id == id, orElse: () => fallback);

  String get labelKey => 'workbench.theme.$id';

  ({Color topLeft, Color topRight, Color bottomLeft, Color bottomRight})
  get swatch => (
    topLeft: Color(0xff000000 | _first),
    topRight: Color(0xff000000 | _third),
    bottomLeft: Color(0xff000000 | _second),
    bottomRight: Color(0xff000000 | (_fourth ?? _second)),
  );

  WorkbenchColors colors(Brightness brightness) {
    final (light, dark) = _paletteColors[this]!;
    return brightness == Brightness.dark ? dark : light;
  }
}

typedef WorkbenchNoteColors = ({
  Color surface,
  Color ink,
  Color muted,
  Color rule,
});
typedef WorkbenchSyntaxColors = ({
  Color key,
  Color string,
  Color literal,
  Color number,
});

@immutable
class WorkbenchColors {
  const WorkbenchColors({
    required this.canvas,
    required this.header,
    required this.face,
    required this.field,
    required this.line,
    required this.ink,
    required this.secondary,
    required this.muted,
    required this.action,
    required this.onAction,
    required this.activeBackground,
    required this.activeForeground,
    required this.focus,
    required this.result,
    required this.hole,
    required this.holeDeep,
    required this.warning,
    required this.note,
    required this.syntax,
  });

  final Color canvas;
  final Color header;
  final Color face;
  final Color field;
  final Color line;
  final Color ink;
  final Color secondary;
  final Color muted;
  final Color action;
  final Color onAction;
  final Color activeBackground;
  final Color activeForeground;
  final Color focus;
  final Color result;
  final Color hole;
  final Color holeDeep;
  final Color warning;
  final WorkbenchNoteColors note;
  final WorkbenchSyntaxColors syntax;
}

typedef PaperStock = ({Color surface, Color field, Color muted});

PaperStock? paperStockFor(
  String toolkit,
  String toolId,
  Brightness brightness,
) {
  final stock = switch ((toolkit, toolId)) {
    ('num', _) ||
    (_, 'num.hex_to_decimal') ||
    (_, 'num.decimal_to_hex') ||
    (_, 'num.binary_to_decimal') ||
    (_, 'num.decimal_to_binary') => _numberStock,
    (_, 'convert.json_format') || (_, 'convert.json_minify') => _jsonStock,
    (_, 'text.regex_match') => _regexStock,
    ('embed', _) || (_, 'embed.transform_tools') => _embedStock,
    ('convert', _) => _encodingStock,
    _ => null,
  };
  if (stock == null) return null;
  final (light, dark) = stock;
  return brightness == Brightness.dark ? dark : light;
}

const _encodingStock = (
  (
    surface: Color(0xffe4f2f8),
    field: Color(0xffcfe5ee),
    muted: Color(0xff365c68),
  ),
  (
    surface: Color(0xff304a54),
    field: Color(0xff233b45),
    muted: Color(0xffc4dfe7),
  ),
);
const _numberStock = (
  (
    surface: Color(0xffe4f3e9),
    field: Color(0xffcfe8d9),
    muted: Color(0xff3c6251),
  ),
  (
    surface: Color(0xff304b3d),
    field: Color(0xff223b30),
    muted: Color(0xffc4dfce),
  ),
);
const _jsonStock = (
  (
    surface: Color(0xffeeeafb),
    field: Color(0xffded8f2),
    muted: Color(0xff5b5574),
  ),
  (
    surface: Color(0xff443e5a),
    field: Color(0xff332d49),
    muted: Color(0xffdad0ee),
  ),
);
const _regexStock = (
  (
    surface: Color(0xfffbe9e8),
    field: Color(0xfff3d5d4),
    muted: Color(0xff755454),
  ),
  (
    surface: Color(0xff583d40),
    field: Color(0xff432c30),
    muted: Color(0xffead0cf),
  ),
);
const _embedStock = (
  (
    surface: Color(0xfffcebdd),
    field: Color(0xfff2d9c7),
    muted: Color(0xff705746),
  ),
  (
    surface: Color(0xff574538),
    field: Color(0xff433226),
    muted: Color(0xffebd5c3),
  ),
);
