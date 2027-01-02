import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/state/accent.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/theme/workbench_palette.dart';

UpegTokens _tokens(
  WorkbenchPalette palette, [
  Brightness brightness = Brightness.light,
  Accent accent = Accent.green,
]) => UpegTheme.forWorkbench(
  palette,
  accent: accent,
  brightness: brightness,
).extension<UpegTokens>()!;

void main() {
  test('should use the approved canvas and action colors in both modes', () {
    const expected = {
      WorkbenchPalette.soda: (0xffdcedff, 0xff175bdf, 0xff0c1a32, 0xff87baff),
      WorkbenchPalette.citrus: (0xfffff0d3, 0xff146253, 0xff172a24, 0xffb3e4ce),
      WorkbenchPalette.mint: (0xffccf2e8, 0xff00725f, 0xff072825, 0xff76f2cb),
      WorkbenchPalette.berry: (0xffe8e2ff, 0xff7141da, 0xff221734, 0xffc9a6ff),
      WorkbenchPalette.paper: (0xfff4f0e8, 0xff222b2c, 0xff202925, 0xfff4f7f1),
      WorkbenchPalette.classic: (
        0xffebedea,
        0xff202522,
        0xff202522,
        0xfff8faf7,
      ),
    };
    for (final entry in expected.entries) {
      final (lightCanvas, lightAction, darkCanvas, darkAction) = entry.value;
      final light = _tokens(entry.key);
      final dark = _tokens(entry.key, Brightness.dark);
      expect(light.bg, Color(lightCanvas), reason: entry.key.name);
      expect(light.accent, Color(lightAction), reason: entry.key.name);
      expect(dark.bg, Color(darkCanvas), reason: entry.key.name);
      expect(dark.accent, Color(darkAction), reason: entry.key.name);
    }
  });

  test(
    'should keep text, action labels, and outlines legible in every palette',
    () {
      for (final palette in WorkbenchPalette.values) {
        for (final brightness in Brightness.values) {
          final tokens = _tokens(palette, brightness);
          for (final (ink, backdrop) in [
            (tokens.fg, tokens.bg),
            (tokens.fg2, tokens.header),
            (tokens.fg3, tokens.surface2),
            (tokens.result, tokens.surface),
            (tokens.onAccent, tokens.accent),
            (tokens.activeFg, tokens.activeBg),
          ]) {
            expect(
              UpegTokens.contrastRatio(ink, backdrop),
              greaterThanOrEqualTo(UpegTokens.minAaContrast),
              reason: '${palette.name} / $brightness: $ink on $backdrop',
            );
          }
          for (final backdrop in [tokens.bg, tokens.surface, tokens.surface2]) {
            expect(
              UpegTokens.contrastRatio(tokens.focusRing, backdrop),
              greaterThanOrEqualTo(UpegTokens.minNonTextContrast),
              reason: '${palette.name} / $brightness: focus on $backdrop',
            );
            expect(
              UpegTokens.contrastRatio(tokens.fieldOutline, backdrop),
              greaterThanOrEqualTo(UpegTokens.minNonTextContrast),
              reason: '${palette.name} / $brightness: edge on $backdrop',
            );
          }
        }
      }
    },
  );

  test(
    'should apply paper pin stocks by tool and keep memo colors in all palettes',
    () {
      final paper = _tokens(WorkbenchPalette.paper);
      final encoded = paper.forTool('convert', 'convert.base64_encode');
      expect(encoded.surface, const Color(0xffe4f2f8));
      expect(encoded.surface2, const Color(0xffcfe5ee));
      expect(encoded.fg3, const Color(0xff365c68));
      expect(
        encoded.forTool('convert', 'convert.base64_encode').surface,
        encoded.surface,
      );
      expect(
        paper.forTool('num', 'num.binary_to_decimal').surface,
        const Color(0xffe4f3e9),
      );
      expect(
        paper.forTool('convert', 'convert.json_format').surface,
        const Color(0xffeeeafb),
      );
      expect(
        paper.forTool('text', 'text.regex_match').surface,
        const Color(0xfffbe9e8),
      );
      expect(
        paper.forTool('embed', 'embed.transform_tools').surface,
        const Color(0xfffcebdd),
      );
      expect(paper.forTool('unknown', 'unknown').surface, paper.surface);
      expect(
        _tokens(
          WorkbenchPalette.paper,
          Brightness.dark,
        ).forTool('convert', 'convert.base64_decode').surface,
        const Color(0xff304a54),
      );
      final memo = _tokens(
        WorkbenchPalette.soda,
      ).forTool('memo', 'memo.scratch');
      expect(memo.surface, const Color(0xfffff3a9));
      expect(memo.fg, const Color(0xff5d4511));
      expect(memo.noteLine, const Color(0xffe8d785));
    },
  );

  test(
    'should preserve custom accent and pin-kind colors when changing palettes',
    () {
      for (final brightness in Brightness.values) {
        final soda = _tokens(WorkbenchPalette.soda, brightness, Accent.pink);
        final paper = _tokens(WorkbenchPalette.paper, brightness, Accent.pink);
        expect(
          soda.accent,
          UpegTheme.accentPaletteColor(Accent.pink, brightness),
        );
        expect(paper.accent, soda.accent);
        expect(paper.onAccent, soda.onAccent);
        expect(
          paper.pinKindColor(UpegPinKind.inline),
          soda.pinKindColor(UpegPinKind.inline),
        );
      }
    },
  );
}
