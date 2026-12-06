import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/i18n.dart' show LocaleDto;
import 'package:upeg/src/rust/api/palette.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart' show PinKindDto, ToolDto;
import 'package:upeg/src/widgets/expanded_modal/kind_badge.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/widgets/palette_overlay.dart';

import '../test_helpers/fake_keyboard_resolver.dart';
import '../test_helpers/pegboard_selection_overrides.dart';

part 'palette_overlay_discovery_cases.dart';

const Map<String, Map<LocaleDto, String>> _fakeCatalog = {
  ..._discoveryTranslations,
  'modal.pin.failed_generic': {
    LocaleDto.en: 'Could not pin tool. Try again.',
    LocaleDto.ko: '도구를 핀으로 추가하지 못했습니다. 다시 시도하세요.',
  },
  'modal.pin.no_active_board': {
    LocaleDto.en: 'no active board to pin into',
    LocaleDto.ko: '핀할 활성 보드가 없습니다',
  },
  'palette.placeholder': {
    LocaleDto.en: 'search tools, paste, or type a command…',
    LocaleDto.ko: '도구 검색, 붙여넣기 또는 명령 입력…',
  },
  'palette.empty_toolbox': {
    LocaleDto.en: 'toolbox empty.',
    LocaleDto.ko: '툴박스가 비어 있습니다.',
  },
  'palette.footer.navigate': {LocaleDto.en: 'navigate', LocaleDto.ko: '이동'},
  'palette.footer.open': {LocaleDto.en: 'open', LocaleDto.ko: '열기'},
  'palette.footer.open_pin': {
    LocaleDto.en: 'open + pin',
    LocaleDto.ko: '열기 + 핀',
  },
};

String _fakeTranslate(String key, LocaleDto locale) {
  return _fakeCatalog[key]?[locale] ?? key;
}

String _fakeTranslateArgs(
  String key,
  LocaleDto locale,
  List<String> argKeys,
  List<String> argVals,
) {
  if (key == 'palette.no_match') {
    final needleIdx = argKeys.indexOf('needle');
    final needle = needleIdx >= 0 ? argVals[needleIdx] : '';
    return switch (locale) {
      LocaleDto.en => 'no tools match "$needle"',
      LocaleDto.ko => '"$needle"와(과) 일치하는 도구가 없습니다',
    };
  }
  if (key == 'palette.footer.summary') {
    final countIdx = argKeys.indexOf('count');
    final totalIdx = argKeys.indexOf('total');
    final count = countIdx >= 0 ? argVals[countIdx] : '';
    final total = totalIdx >= 0 ? argVals[totalIdx] : '';
    return switch (locale) {
      LocaleDto.en => '$count tools · $total boards',
      LocaleDto.ko => '도구 $count개 · 보드 $total개',
    };
  }
  if (key == 'modal.pin.success') {
    final toolIdx = argKeys.indexOf('tool_id');
    final boardIdx = argKeys.indexOf('board');
    final tool = toolIdx >= 0 ? argVals[toolIdx] : '';
    final board = boardIdx >= 0 ? argVals[boardIdx] : '';
    return switch (locale) {
      LocaleDto.en => 'pinned $tool to $board',
      LocaleDto.ko => '$tool을(를) $board에 핀했습니다',
    };
  }
  return key;
}

/// Builds a PaletteOverlay with the FRB `searchTools` boundary swapped for
/// an in-memory matcher so widget tests never load the native dylib.
Widget _harness({
  required List<PaletteHit> hits,
  required void Function(PaletteHit) onPick,
  PaletteHitCallback? onPickWithPin,
  Widget Function(PaletteHitCallback onPick)? childBuilder,
  List<BoardDto> boards = const <BoardDto>[BoardDto(key: 'dev', title: 'Dev')],
  Set<BoardKey> pinnedBoards = const <BoardKey>{},
  LocaleDto locale = LocaleDto.en,
  String? currentBoardKey,
  AddPinMutator? addPin,
  List<ToolDto>? tools,
  List<PlacementDto> placements = const [],
}) {
  return ProviderScope(
    overrides: [
      ...pegboardSelectionOverrides(boardKey: currentBoardKey),
      layoutLoaderProvider.overrideWithValue(
        (query) => LayoutSnapshotDto(
          boardKey: query.boardKey.value,
          boardCols: 6,
          placements: placements,
        ),
      ),
      paletteSearcherProvider.overrideWith((ref) {
        return (query) {
          final needle = query.toLowerCase();
          return [
            for (final hit in hits)
              if (hit.id.toLowerCase().contains(needle) ||
                  hit.label.toLowerCase().contains(needle))
                hit,
          ];
        };
      }),
      boardsLoaderProvider.overrideWith(
        (ref) =>
            () => boards,
      ),
      pinnedBoardsLoaderProvider.overrideWith(
        (ref) =>
            (toolId) => pinnedBoards,
      ),
      localeProvider.overrideWithValue(locale),
      i18nTranslateOverride.overrideWithValue(_fakeTranslate),
      i18nTranslateArgsOverride.overrideWithValue(_fakeTranslateArgs),
      fakeKeyboardResolverOverride,
      if (addPin != null) addPinMutatorProvider.overrideWithValue(addPin),
      if (tools != null)
        toolsLoaderProvider.overrideWith(
          (ref) =>
              () => tools,
        ),
    ],
    child: MaterialApp(
      home: _PaletteHarnessHost(
        currentBoardKey: currentBoardKey,
        child:
            childBuilder?.call((hit, pinKey) {
              onPickWithPin?.call(hit, pinKey);
              onPick(hit);
            }) ??
            PaletteOverlay(
              onPick: (hit, pinKey) {
                onPickWithPin?.call(hit, pinKey);
                onPick(hit);
              },
            ),
      ),
    ),
  );
}

/// Drives `currentBoardKeyProvider` via a `Notifier.select` call before
/// the PaletteOverlay first paints, so widget tests can exercise the
/// Cmd+Enter pin-and-open path without needing a full BoardPage.
class _PaletteHarnessHost extends ConsumerStatefulWidget {
  const _PaletteHarnessHost({
    required this.currentBoardKey,
    required this.child,
  });

  final String? currentBoardKey;
  final Widget child;

  @override
  ConsumerState<_PaletteHarnessHost> createState() =>
      _PaletteHarnessHostState();
}

class _PaletteHarnessHostState extends ConsumerState<_PaletteHarnessHost> {
  @override
  void initState() {
    super.initState();
    final key = widget.currentBoardKey;
    if (key != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(currentBoardKeyProvider.notifier).select(BoardKey.parse(key));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: widget.child);
  }
}

class _PaletteDialogButton extends StatelessWidget {
  const _PaletteDialogButton({required this.onPick});

  final PaletteHitCallback onPick;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      key: const Key('open-palette-dialog'),
      onPressed: () => showPaletteOverlay(context, onPick: onPick),
      child: const Text('open'),
    );
  }
}

void main() {
  group('PaletteOverlay', () {
    testWidgets(
      'paletteoverlay_lists_pinnable_tools_even_with_an_empty_query',
      (tester) async {
        const hits = [
          PaletteHit(
            id: 'num.hex_to_decimal',
            label: 'hex → dec',
            description: '',
            score: 1.0,
            pinKind: PinKindDto.inline,
          ),
        ];
        await tester.pumpWidget(
          _harness(hits: hits, onPick: (_) {}, currentBoardKey: 'dev'),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('palette-hit-num.hex_to_decimal')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('palette-add-num.hex_to_decimal')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('palette-board-chips-num.hex_to_decimal')),
          findsNothing,
        );
        expect(find.byKey(const Key('palette-empty-hint')), findsNothing);
      },
    );

    _paletteDiscoveryCases();

    testWidgets(
      'paletteoverlay_adds_a_new_pin_each_time_for_the_current_board',
      (tester) async {
        PaletteHit? picked;
        final pinCalls = <(BoardKey, ToolId)>[];
        var nextPin = 0;
        const hits = [
          PaletteHit(
            id: 'num.hex_to_decimal',
            label: 'hex → dec',
            description: '',
            score: 1.0,
            pinKind: PinKindDto.inline,
          ),
        ];
        await tester.pumpWidget(
          _harness(
            hits: hits,
            onPick: (hit) => picked = hit,
            currentBoardKey: 'dev',
            boards: const [
              BoardDto(key: 'dev', title: 'Dev'),
              BoardDto(key: 'ops', title: 'Ops'),
            ],
            addPin: (board, tool) {
              pinCalls.add((board, tool));
              return 'newPin${++nextPin}';
            },
          ),
        );
        await tester.pumpAndSettle();

        final addButton = find.byKey(
          const Key('palette-add-num.hex_to_decimal'),
        );
        expect(
          addButton,
          findsOneWidget,
          reason: 'only the current board has an add button',
        );
        await tester.tap(addButton);
        await tester.pumpAndSettle();
        await tester.tap(addButton);
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(MaterialApp)),
        );
        expect(
          picked,
          isNull,
          reason: 'adding a placement does not open the tool',
        );
        expect(pinCalls, [
          (BoardKey.parse('dev'), ToolId.parse('num.hex_to_decimal')),
          (BoardKey.parse('dev'), ToolId.parse('num.hex_to_decimal')),
        ]);
        expect(container.read(focusedPinProvider), PinId.parse('newPin2'));
        expect(
          find.byKey(const Key('palette-board-chip-num.hex_to_decimal-dev')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('palette-board-chip-num.hex_to_decimal-ops')),
          findsNothing,
        );
      },
    );

    testWidgets('pin_failure_stays_visible_and_the_row_action_can_retry', (
      tester,
    ) async {
      var shouldFail = true;
      var attempts = 0;
      PaletteHit? picked;
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(
        _harness(
          hits: hits,
          onPick: (hit) => picked = hit,
          currentBoardKey: 'dev',
          addPin: (_, _) {
            attempts += 1;
            if (shouldFail) throw StateError('store unavailable');
            return 'retry-pin';
          },
        ),
      );
      await tester.pumpAndSettle();

      final addButton = find.byKey(const Key('palette-add-num.hex_to_decimal'));
      await tester.tap(addButton);
      await tester.pumpAndSettle();

      expect(find.text('Could not pin tool. Try again.'), findsOneWidget);
      expect(find.byKey(const Key('palette-pin-feedback')), findsOneWidget);
      expect(find.byType(PaletteOverlay), findsOneWidget);
      expect(picked, isNull);

      shouldFail = false;
      await tester.tap(addButton);
      await tester.pumpAndSettle();

      expect(find.text('pinned num.hex_to_decimal to Dev'), findsOneWidget);
      expect(find.byKey(const Key('palette-pin-feedback')), findsOneWidget);
      expect(attempts, 2);
      expect(picked, isNull, reason: 'the row pin action does not open a tool');
    });

    testWidgets('failed_open_and_pin_keeps_the_tool_unopened_for_retry', (
      tester,
    ) async {
      PaletteHit? picked;
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(
        _harness(
          hits: hits,
          onPick: (hit) => picked = hit,
          currentBoardKey: 'dev',
          addPin: (_, _) => throw StateError('store unavailable'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'hex');
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(picked, isNull, reason: 'a failed add must not dispatch the hit');
      expect(find.byType(PaletteOverlay), findsOneWidget);
      expect(find.text('Could not pin tool. Try again.'), findsOneWidget);
    });

    testWidgets(
      'paletteoverlay_shows_a_korean_search_placeholder_in_locale_ko',
      (tester) async {
        await tester.pumpWidget(
          _harness(hits: const [], onPick: (_) {}, locale: LocaleDto.ko),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('search tools, paste, or type a command…'),
          findsNothing,
        );
        expect(find.text('도구 검색, 붙여넣기 또는 명령 입력…'), findsWidgets);
      },
    );

    testWidgets('paletteoverlay_renders_hits_matching_the_query', (
      tester,
    ) async {
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: 'hex string to decimal',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
        PaletteHit(
          id: 'convert.base64_decode',
          label: 'base64 decode',
          description: '',
          score: 0.5,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(_harness(hits: hits, onPick: (_) {}));

      await tester.enterText(find.byType(TextField), 'hex');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('palette-hit-num.hex_to_decimal')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('palette-hit-convert.base64_decode')),
        findsNothing,
      );
      expect(find.text('hex → dec'), findsOneWidget);
    });

    testWidgets('paletteoverlay_discloses_identity_for_the_highlighted_row', (
      tester,
    ) async {
      // Identity is progressively disclosed on the highlighted result.
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
        PaletteHit(
          id: 'web.transform_tools',
          label: 'transform.tools',
          description: '',
          score: 0.5,
          pinKind: PinKindDto.embed,
        ),
      ];
      await tester.pumpWidget(_harness(hits: hits, onPick: (_) {}));

      // Query that matches both hits via case-insensitive substring.
      await tester.enterText(find.byType(TextField), 'o');
      await tester.pumpAndSettle();

      expect(find.byType(KindBadge), findsOneWidget);
      expect(
        find.byKey(const Key('palette-kind-badge-num.hex_to_decimal')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('palette-kind-badge-web.transform_tools')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('palette-kind-badge-num.hex_to_decimal')),
        findsNothing,
      );
    });

    testWidgets('paletteoverlay_shows_no_results_when_nothing_matches', (
      tester,
    ) async {
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(_harness(hits: hits, onPick: (_) {}));

      await tester.enterText(find.byType(TextField), 'zzzzz');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('palette-no-results')), findsOneWidget);
      // The no-match cell echoes the trimmed query so the user sees
      // what they typed.
      // Translated through `palette.no_match` with `{needle}` arg.
      expect(find.text('no tools match "zzzzz"'), findsOneWidget);
    });

    testWidgets(
      'paletteoverlay_shows_the_empty_toolbox_message_when_the_toolbox_is_empty',
      (tester) async {
        // H07 — when no tools are registered at all, the palette must
        // surface the localised `palette.empty_toolbox` copy instead of
        // the generic "type to search" placeholder. The empty-toolbox
        // copy shows only when the toolbox has no items AND the query
        // is empty.
        //
        // Override `toolsLoaderProvider` with an empty list and pass an
        // empty palette hits list so the searcher would never return a
        // match. Empty query → must show the empty-toolbox copy, NOT
        // the placeholder.
        await tester.pumpWidget(
          _harness(hits: const [], tools: const <ToolDto>[], onPick: (_) {}),
        );
        await tester.pumpAndSettle();

        // The empty-toolbox surface must mount with a stable key so the
        // BoardPage / popup can hook telemetry on the same widget.
        expect(
          find.byKey(const Key('palette-empty-toolbox')),
          findsOneWidget,
          reason:
              'Empty toolbox must use the dedicated `palette-empty-toolbox` key',
        );
        expect(find.text('toolbox empty.'), findsWidgets);
        // And the bare placeholder hint MUST NOT appear — the palette
        // distinguishes "type to search" (toolbox has tools) from
        // "toolbox is empty" (no tools registered at all).
        expect(
          find.byKey(const Key('palette-empty-hint')),
          findsNothing,
          reason:
              'Placeholder hint must NOT mount when the toolbox itself is empty',
        );
      },
    );

    testWidgets('paletteoverlay_cmd_enter_adds_and_returns_the_new_pin', (
      tester,
    ) async {
      PaletteHit? picked;
      PinKey? pickedPin;
      final pinCalls = <(BoardKey, ToolId)>[];
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(
        _harness(
          hits: hits,
          onPick: (hit) => picked = hit,
          onPickWithPin: (hit, pinKey) => pickedPin = pinKey,
          currentBoardKey: 'dev',
          addPin: (board, tool) {
            pinCalls.add((board, tool));
            return 'newPin1';
          },
        ),
      );

      await tester.enterText(find.byType(TextField), 'hex');
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      expect(picked?.id, 'num.hex_to_decimal');
      expect(pickedPin, (BoardKey.parse('dev'), PinId.parse('newPin1')));
      expect(pinCalls, [
        (BoardKey.parse('dev'), ToolId.parse('num.hex_to_decimal')),
      ]);
      expect(container.read(currentBoardKeyProvider), BoardKey.parse('dev'));
      expect(container.read(focusedPinProvider), PinId.parse('newPin1'));
    });

    testWidgets(
      'should pin and activate the focused row when Ctrl+Enter is pressed',
      (tester) async {
        const first = PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex to decimal',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        );
        const second = PaletteHit(
          id: 'convert.base64_decode',
          label: 'base64 decode',
          description: '',
          score: 0.9,
          pinKind: PinKindDto.inline,
        );
        final pinCalls = <ToolId>[];
        PaletteHit? selected;
        final robot = _PaletteKeyboardRobot(tester);
        await tester.pumpWidget(
          _harness(
            hits: const [first, second],
            onPick: (hit) => selected = hit,
            currentBoardKey: 'dev',
            addPin: (_, tool) {
              pinCalls.add(tool);
              return 'keyboard-pin';
            },
          ),
        );
        await tester.pumpAndSettle();

        await robot.tabToHit(second.id);
        await robot.pinFocusedHit();

        expect(pinCalls, [ToolId.parse(second.id)]);
        expect(selected, second);
      },
    );

    testWidgets(
      'should keep query Enter and Escape in an active IME composition',
      (tester) async {
        const hit = PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex to decimal',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        );
        PaletteHit? selected;
        final robot = _PaletteKeyboardRobot(tester);
        await tester.pumpWidget(
          _harness(
            hits: const [hit],
            onPick: (hit) => selected = hit,
            childBuilder: (onPick) => _PaletteDialogButton(onPick: onPick),
          ),
        );

        await robot.open();
        await robot.composeQuery('hex');
        await robot.press(LogicalKeyboardKey.enter);
        await robot.press(LogicalKeyboardKey.escape);

        robot.expectOpen(true);
        expect(selected, isNull);
      },
    );

    testWidgets(
      'paletteoverlay_arrowdown_then_enter_selects_the_highlighted_hit',
      (tester) async {
        PaletteHit? picked;
        const hits = [
          PaletteHit(
            id: 'num.hex_to_decimal',
            label: 'hex -> dec',
            description: '',
            score: 1.0,
            pinKind: PinKindDto.inline,
          ),
          PaletteHit(
            id: 'convert.base64_decode',
            label: 'base64 decode',
            description: '',
            score: 0.9,
            pinKind: PinKindDto.inline,
          ),
        ];
        await tester.pumpWidget(
          _harness(hits: hits, onPick: (hit) => picked = hit),
        );

        await tester.enterText(find.byType(TextField), 'convert');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(picked?.id, 'convert.base64_decode');
      },
    );

    testWidgets(
      'paletteoverlay_escape_closes_the_dialog_without_a_transition',
      (tester) async {
        const hits = [
          PaletteHit(
            id: 'num.hex_to_decimal',
            label: 'hex -> dec',
            description: '',
            score: 1.0,
            pinKind: PinKindDto.inline,
          ),
        ];
        await tester.pumpWidget(
          _harness(
            hits: hits,
            onPick: (_) {},
            childBuilder: (onPick) => _PaletteDialogButton(onPick: onPick),
          ),
        );

        await tester.tap(find.byKey(const Key('open-palette-dialog')));
        await tester.pump();
        expect(find.byType(PaletteOverlay), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();

        expect(find.byType(PaletteOverlay), findsNothing);
      },
    );

    testWidgets('the_paletteoverlay_footer_shows_a_match_count_summary', (
      tester,
    ) async {
      // H09 — footer shows a match-count summary.
      // Two hits → "2 tools" / "2 도구" — body uses the trimmed query
      // match count via the `palette.count` template.
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
        PaletteHit(
          id: 'convert.base64_decode',
          label: 'base64 decode',
          description: '',
          score: 0.9,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(_harness(hits: hits, onPick: (_) {}));

      await tester.enterText(find.byType(TextField), 'e');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('palette-count-summary')), findsOneWidget);
      expect(find.text('navigate'), findsOneWidget);
      expect(find.text('open'), findsOneWidget);
      expect(find.text('open + pin'), findsOneWidget);
      // The label text should contain the integer count of visible hits.
      final summaryText =
          (tester.widget(find.byKey(const Key('palette-count-summary')))
                  as Text)
              .data;
      expect(summaryText, contains('2'));
    });

    testWidgets('paletteoverlay_shows_all_results_beyond_nine', (tester) async {
      // The search surface must expose every returned tool. The dialog
      // height stays bounded; the ListView scrolls instead of hiding rows.
      final hits = List<PaletteHit>.generate(
        12,
        (i) => PaletteHit(
          id: 'test.tool_$i',
          label: 'tool $i',
          description: '',
          score: 1.0 - (i * 0.01),
          pinKind: PinKindDto.inline,
        ),
      );
      await tester.pumpWidget(_harness(hits: hits, onPick: (_) {}));

      await tester.enterText(find.byType(TextField), 'tool');
      await tester.pumpAndSettle();

      final list = tester.widget<ListView>(find.byType(ListView));
      final delegate = list.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegate.childCount, 12);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('palette-hit-test.tool_11')),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('tool 11'), findsOneWidget);
    });

    testWidgets(
      'paletteoverlay_arrowdown_scrolls_to_reveal_the_highlighted_row_when_results_overflow',
      (tester) async {
        // Generate enough hits to overflow the 480px palette height.
        final hits = List<PaletteHit>.generate(
          20,
          (i) => PaletteHit(
            id: 'test.tool_$i',
            label: 'tool $i',
            description: '',
            score: 1.0 - (i * 0.01),
            pinKind: PinKindDto.inline,
          ),
        );
        await tester.pumpWidget(_harness(hits: hits, onPick: (_) {}));

        await tester.enterText(find.byType(TextField), 'tool');
        await tester.pumpAndSettle();

        // Navigate to the 15th item (index 14) which should be off-screen.
        for (var i = 0; i < 14; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
        }
        // Wait for scroll animation to complete.
        await tester.pumpAndSettle(const Duration(milliseconds: 200));

        // Verify the highlighted item is visible by finding its text.
        expect(find.text('tool 14'), findsOneWidget);
      },
    );

    testWidgets('paletteoverlay_calls_onpick_when_a_hit_is_tapped', (
      tester,
    ) async {
      PaletteHit? picked;
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(
        _harness(hits: hits, onPick: (hit) => picked = hit),
      );

      await tester.enterText(find.byType(TextField), 'hex');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('palette-hit-num.hex_to_decimal')),
      );
      await tester.pumpAndSettle();

      expect(picked?.id, 'num.hex_to_decimal');
    });

    testWidgets('paletteoverlay_enter_does_not_jump_when_nothing_is_pinned', (
      tester,
    ) async {
      PaletteHit? picked;
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(
        _harness(
          hits: hits,
          onPick: (hit) => picked = hit,
          currentBoardKey: 'dev',
          boards: const [
            BoardDto(key: 'dev', title: 'Dev'),
            BoardDto(key: 'ops', title: 'Ops'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'hex');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      expect(
        picked?.id,
        'num.hex_to_decimal',
        reason: 'the run itself proceeds as before',
      );
      expect(container.read(currentBoardKeyProvider), BoardKey.parse('dev'));
      expect(
        container.read(focusedPinProvider),
        isNull,
        reason: 'with no pin there is nothing to focus',
      );
    });

    testWidgets('open_and_pin_reports_when_no_board_is_active', (tester) async {
      PaletteHit? picked;
      const hits = [
        PaletteHit(
          id: 'num.hex_to_decimal',
          label: 'hex → dec',
          description: '',
          score: 1.0,
          pinKind: PinKindDto.inline,
        ),
      ];
      await tester.pumpWidget(
        _harness(hits: hits, onPick: (hit) => picked = hit),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(find.byType(PaletteOverlay), findsOneWidget);
      expect(find.text('no active board to pin into'), findsOneWidget);
    });
  });
}

class _PaletteKeyboardRobot {
  _PaletteKeyboardRobot(this.tester);

  final WidgetTester tester;

  Future<void> open() async {
    await tester.tap(find.byKey(const Key('open-palette-dialog')));
    await tester.pumpAndSettle();
  }

  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> tabToHit(String id) async {
    for (var i = 0; i < 10; i++) {
      await press(LogicalKeyboardKey.tab);
      final focus = FocusManager.instance.primaryFocus?.context;
      if (find
          .ancestor(
            of: find.byElementPredicate((element) => element == focus),
            matching: find.byKey(ValueKey('palette-hit-$id')),
          )
          .evaluate()
          .isNotEmpty) {
        return;
      }
    }
    fail('Tab did not reach palette row $id');
  }

  Future<void> pinFocusedHit() async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await press(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  Future<void> composeQuery(String text) async {
    await tester.showKeyboard(find.byType(TextField));
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: TextRange(start: 0, end: text.length),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectOpen(bool expected) => expect(
    find.byType(PaletteOverlay),
    expected ? findsOneWidget : findsNothing,
  );
}
