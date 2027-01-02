/// Board cards reserve footer space only for a visible status.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/brand/upeg_logo_geometry.g.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/rust/api/tools.dart' as rust_tools;
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/pin.dart';
import 'package:upeg/src/widgets/pin/pin_footer.dart';
import 'package:upeg/src/widgets/pin/pin_body.dart';
import 'package:upeg/src/widgets/pin/pin_move_handle.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';

import '../test_helpers/i18n_test_catalog.dart';

const _placement = PlacementDto(
  toolId: 'num.hex_to_decimal',
  pinId: 'num.hex_to_decimal',
  x: 0,
  y: 0,
  w: 1,
  h: 1,
);

const _gasResult = rust_tools.CanonicalToolResult(
  ok: true,
  primaryOutputId: 'gwei',
  outputs: [
    rust_tools.CanonicalOutputEntry(
      id: 'gwei',
      label: 'g',
      kind: 'number',
      value: rust_tools.CanonicalOutputValue.number(value: 32.5),
    ),
  ],
);

/// Pumps [pin] in a production-sized (168x150) cell.
Future<void> _pumpPin(
  WidgetTester tester,
  Pin pin, {
  ThemeData? theme,
  double textScale = 1,
  PinHandleStyleDto handleStyle = PinHandleStyleDto.peg,
}) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...i18nTestOverrides,
        tweaksLoaderProvider.overrideWith(
          (ref) =>
              () => TweaksDto(
                theme: 'Dark',
                accent: 'Green',
                showHoles: true,
                locale: 'En',
                localHttpHost: false,
                pinHandleStyle: handleStyle,
              ),
        ),
        tweaksSaverProvider.overrideWith((ref) => (_) {}),
      ],
      child: MaterialApp(
        theme: theme ?? UpegTheme.darkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(body: SizedBox(width: 168, height: 150, child: pin)),
      ),
    ),
  );
}

Pin _pin({
  UpegPinKind? kind,
  bool running = false,
  bool stale = false,
  bool restored = false,
  bool showMoveHandle = false,
}) => Pin(
  placement: _placement,
  toolLabel: 'hex → dec',
  toolDescription: 'Converts a hex string.',
  pinKind: kind,
  outputResult: restored ? _gasResult : null,
  restoredAt: restored
      ? DateTime.now().subtract(const Duration(minutes: 5))
      : null,
  running: running,
  stale: stale,
  showMoveHandle: showMoveHandle,
);

double _footerHeight(WidgetTester tester) =>
    tester.getSize(find.byType(PinFooter)).height;

void main() {
  group('Pin footer', () {
    testWidgets('an_idle_footer_does_not_use_card_space', (tester) async {
      for (final kind in UpegPinKind.values) {
        await _pumpPin(tester, _pin(kind: kind));

        expect(find.byType(PinFooter), findsOneWidget, reason: kind.name);
        expect(
          find.descendant(
            of: find.byType(PinFooter),
            matching: find.byType(Text),
          ),
          findsNothing,
          reason: '${kind.name} footer must not repeat the kind or invoker',
        );
        expect(find.text(kind.label), findsNothing);
        expect(_footerHeight(tester), 0);
      }
    });

    testWidgets('status appears below the body at each text scale', (
      tester,
    ) async {
      for (final scale in <double>[1, 1.5, 2]) {
        await _pumpPin(
          tester,
          _pin(kind: UpegPinKind.inline),
          textScale: scale,
        );
        final idleHeight = _footerHeight(tester);
        final idleBody = tester.getRect(find.byType(PinBody));
        for (final pin in [
          _pin(kind: UpegPinKind.inline, running: true),
          _pin(kind: UpegPinKind.inline, stale: true),
          _pin(kind: UpegPinKind.inline, restored: true),
        ]) {
          await _pumpPin(tester, pin, textScale: scale);
          expect(_footerHeight(tester), greaterThan(idleHeight));
          final body = tester.getRect(find.byType(PinBody));
          expect(body.topLeft, idleBody.topLeft);
          expect(body.bottom, lessThan(idleBody.bottom));
        }
      }
    });

    testWidgets('running_stale_and_restored_markers_still_render', (
      tester,
    ) async {
      await _pumpPin(
        tester,
        _pin(
          kind: UpegPinKind.live,
          running: true,
          stale: true,
          restored: true,
        ),
      );

      expect(find.byKey(const Key('pin-running-indicator')), findsOneWidget);
      expect(find.byKey(const Key('pin-stale-dot')), findsOneWidget);
      expect(find.byKey(pinRestoredBadgeKey), findsOneWidget);
    });

    testWidgets('large_text_does_not_overflow_the_pin_chrome', (tester) async {
      for (final scale in <double>[1.5, 2]) {
        await _pumpPin(
          tester,
          _pin(
            kind: UpegPinKind.live,
            running: true,
            stale: true,
            restored: true,
            showMoveHandle: true,
          ),
          textScale: scale,
        );

        expect(tester.takeException(), isNull, reason: 'text scale $scale');
      }
    });
  });

  group('Pin handles and title', () {
    testWidgets('the_move_handle_uses_peg_colors_in_both_themes', (
      tester,
    ) async {
      for (final theme in <ThemeData>[
        UpegTheme.darkTheme(),
        UpegTheme.lightTheme(),
      ]) {
        await _pumpPin(tester, _pin(showMoveHandle: true), theme: theme);
        await tester.pumpAndSettle(); // the app animates a theme change

        final tokens = theme.extension<UpegTokens>()!;
        final handle = tester.widget<CustomPaint>(find.byKey(pinMoveHandleKey));
        final painter = handle.painter! as PinMoveHandlePainter;
        expect(painter.head, const Color(upegLogoOrangeArgb));
        final box = tester.getRect(find.byKey(pinChromeContainerKey));
        final grip = tester.getRect(find.byKey(pinMoveHandleKey));
        expect(grip.width, greaterThanOrEqualTo(24));
        expect(grip.height, greaterThanOrEqualTo(24));
        expect(grip.center.dx, box.center.dx);
        expect(grip.top, box.top + PegMountMetrics.top);
        expect(painter.face, tokens.surface);
      }
    });

    testWidgets('handle_and_header_connector_update_live_with_saved_style', (
      tester,
    ) async {
      await _pumpPin(tester, _pin(showMoveHandle: true));

      expect(find.byKey(pinHeaderPegConnectorKey), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Pin)),
        listen: false,
      );
      const dotsTweaks = TweaksDto(
        theme: 'Dark',
        accent: 'Green',
        showHoles: true,
        locale: 'En',
        localHttpHost: false,
        pinHandleStyle: PinHandleStyleDto.dots,
      );
      await container.read(tweaksProvider.notifier).save(dotsTweaks);
      await tester.pumpAndSettle();

      final icon = tester.widget<Icon>(find.byKey(pinMoveHandleKey));
      expect(icon.icon, Icons.drag_indicator);
      expect(icon.size, 18);
      expect(icon.color, UpegTheme.darkTheme().extension<UpegTokens>()!.fg3);
      // Peg mode has the handle paint and header connector. Dots mode uses
      // an Icon and removes the connector.
      expect(find.byKey(pinHeaderPegConnectorKey), findsNothing);

      await container
          .read(tweaksProvider.notifier)
          .save(
            const TweaksDto(
              theme: 'Dark',
              accent: 'Green',
              showHoles: true,
              locale: 'En',
              localHttpHost: false,
              pinHandleStyle: PinHandleStyleDto.peg,
            ),
          );
      await tester.pumpAndSettle();
      expect(find.byKey(pinHeaderPegConnectorKey), findsOneWidget);
      expect(find.byKey(pinMoveHandleKey), findsOneWidget);
    });

    testWidgets('pin color and board appearance update the mounted handle', (
      tester,
    ) async {
      await _pumpPin(
        tester,
        const Pin(
          placement: _placement,
          toolLabel: 'hex → dec',
          showMoveHandle: true,
          pinColorOverride: '#A85483',
        ),
      );
      await tester.pumpAndSettle();
      final grip = find.byKey(pinMoveHandleKey);
      final initial = tester.element(grip);
      PinMoveHandlePainter mount() =>
          tester.widget<CustomPaint>(grip).painter! as PinMoveHandlePainter;
      expect(mount().head.toARGB32(), 0xFFA85483);
      final container = ProviderScope.containerOf(initial, listen: false);
      await container
          .read(tweaksProvider.notifier)
          .save(
            const TweaksDto(
              theme: 'Dark',
              accent: 'Green',
              showHoles: false,
              locale: 'En',
              localHttpHost: false,
              pinHandleStyle: PinHandleStyleDto.peg,
            ),
          );
      await tester.pumpAndSettle();
      expect(mount().head.toARGB32(), 0xFFA85483);
      expect(tester.element(grip), same(initial));
    });

    testWidgets('the_title_is_drawn_once_even_with_a_description', (
      tester,
    ) async {
      await _pumpPin(tester, _pin(kind: UpegPinKind.action));

      expect(find.text('hex → dec'), findsOneWidget);
      expect(find.text('Converts a hex string.'), findsOneWidget);
    });
  });
}
