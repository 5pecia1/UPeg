/// Widget tests for the pegboard drop-target hover highlight
/// ("pegboard expression restoration" spec §2/§3).
///
/// While a pin is being dragged over the grid, `_AbsoluteGrid` must show
/// a `Key('board-canvas-drop-highlight')` overlay sized to the DRAGGED
/// pin's real footprint, coloured by the FRB `preview_push` verdict:
///   * empty preview (anchor rejected)              -> warn,
///   * non-empty preview that displaces ANOTHER pin  -> warn,
///   * non-empty preview that leaves everything else
///     untouched                                     -> accent.
/// The FRB call is intercepted via the typed `pushPreviewLoaderProvider`
/// seam (same pattern as `board_canvas_push_preview_test.dart`) so these
/// tests stay dylib-free; the drag itself is a real gesture simulation
/// (`tester.startGesture` + `moveBy`), matching the drag tests in
/// `board_canvas_test.dart`.
///
/// Also covers the plain mouse-hover border on an EMPTY cell
/// (`Key('board-canvas-cell-hover')`), which is a separate, non-drag
/// affordance (spec §3).
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/push_preview_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_canvas.dart';
import 'package:upeg/src/widgets/board_canvas/drop_targets.dart';
import 'package:upeg/src/widgets/board_canvas/peg_mount.dart';
import 'package:upeg/src/widgets/pin.dart';

import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/board_canvas_harness.dart'
    show boardEditingTestOverride, singlePinMovePreview;

const Key _highlightKey = Key('board-canvas-drop-highlight');
const Key _cellHoverKey = Key('board-canvas-cell-hover');

Widget _harness({
  required LayoutSnapshotDto snapshot,
  required PushPreviewLoader pushPreviewLoader,
  MovePinCallback? onMovePin,
}) {
  return ProviderScope(
    overrides: [
      ...i18nTestOverrides,
      boardEditingTestOverride,
      toolsLoaderProvider.overrideWith(
        (ref) =>
            () => const <ToolDto>[],
      ),
      pushPreviewLoaderProvider.overrideWithValue(pushPreviewLoader),
    ],
    child: MaterialApp(
      theme: UpegTheme.darkTheme(),
      home: Scaffold(
        body: SizedBox(
          width: 2000,
          height: 1000,
          child: debugBoardCanvasGrid(
            snapshot: snapshot,
            onPinTap: (_) {},
            onMovePin: onMovePin,
          ),
        ),
      ),
    ),
  );
}

/// Drags [pinFinder] (default: the sole [Pin]) one cell to the right
/// (column N -> column N+1) via a real pointer gesture, WITHOUT lifting
/// — callers assert on the mid-drag highlight, then must call
/// `gesture.up()` themselves.
Future<TestGesture> _dragOneColumnRight(
  WidgetTester tester, {
  Finder? pinFinder,
  PointerDeviceKind kind = PointerDeviceKind.touch,
}) async {
  final pinCenter = tester.getCenter(pinFinder ?? find.byType(Pin));
  final gesture = await tester.startGesture(pinCenter, kind: kind);
  final step = Offset(UpegSizing.pinCellWidth + UpegSizing.pinGap, 0);
  for (int i = 1; i <= 4; i++) {
    await gesture.moveBy(step / 4);
    await tester.pump(const Duration(milliseconds: 16));
  }
  return gesture;
}

BoxDecoration _highlightDecoration(WidgetTester tester) {
  final decoratedBox = tester.widget<DecoratedBox>(
    find
        .descendant(
          of: find.byKey(_highlightKey),
          matching: find.byType(DecoratedBox),
        )
        .first,
  );
  return decoratedBox.decoration as BoxDecoration;
}

class _DropRobot {
  _DropRobot(this.tester);

  final WidgetTester tester;
  final moves = <(BoardKey, PinId, int, int)>[];

  Future<void> pumpBoard(
    LayoutSnapshotDto snapshot,
    PushPreviewLoader preview,
  ) => tester.pumpWidget(
    _harness(
      snapshot: snapshot,
      pushPreviewLoader: preview,
      onMovePin:
          ({
            required boardKey,
            required pinId,
            required anchorX,
            required anchorY,
          }) => moves.add((boardKey, pinId, anchorX, anchorY)),
    ),
  );

  Future<TestGesture> dragRight({
    String? pinId,
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) => _dragOneColumnRight(
    tester,
    pinFinder: pinId == null
        ? null
        : find.byWidgetPredicate(
            (widget) => widget is Pin && widget.placement.pinId == pinId,
          ),
    kind: kind,
  );

  Future<void> release(TestGesture gesture) async {
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> returnToOrigin(TestGesture gesture) async {
    await gesture.moveBy(
      Offset(-UpegSizing.pinCellWidth - UpegSizing.pinGap, 0),
    );
    await tester.pump();
  }

  void expectWarning(IconData icon) {
    expect(
      find.descendant(
        of: find.byKey(_highlightKey),
        matching: find.byIcon(icon),
      ),
      findsOneWidget,
    );
    final decoration = _highlightDecoration(tester);
    expect(decoration.color, UpegTokens.dark.warn.withValues(alpha: 0.18));
    expect((decoration.border as Border).top.color, UpegTokens.dark.warn);
  }

  void expectNoHighlight() => expect(find.byKey(_highlightKey), findsNothing);
}

void main() {
  test('verdict tracks repeated tools by pin identity', () {
    const current = [
      PlacementDto(toolId: 'same', pinId: 'one', x: 0, y: 0, w: 1, h: 1),
      PlacementDto(toolId: 'same', pinId: 'two', x: 1, y: 0, w: 1, h: 1),
    ];
    const unchanged = [
      PlacementDto(toolId: 'same', pinId: 'one', x: 2, y: 0, w: 1, h: 1),
      PlacementDto(toolId: 'same', pinId: 'two', x: 1, y: 0, w: 1, h: 1),
    ];
    const pushed = [
      PlacementDto(toolId: 'same', pinId: 'one', x: 1, y: 0, w: 1, h: 1),
      PlacementDto(toolId: 'same', pinId: 'two', x: 2, y: 0, w: 1, h: 1),
    ];
    expect(
      dropVerdict(unchanged, PinId.parse('one'), current),
      DropVerdict.accept,
    );
    expect(dropVerdict(pushed, PinId.parse('one'), current), DropVerdict.push);
    expect(dropVerdict([], PinId.parse('one'), current), DropVerdict.reject);
  });

  group('BoardCanvas drop highlight', () {
    testWidgets('a_collision_free_drop_shows_the_accent_highlight', (
      tester,
    ) async {
      const snapshot = LayoutSnapshotDto(
        boardKey: 'dev',
        boardCols: 6,
        placements: [
          PlacementDto(
            toolId: 'fixture.a',
            pinId: 'fixture.a',
            x: 0,
            y: 0,
            w: 1,
            h: 1,
          ),
        ],
      );
      // The dragged tool moving alone, nothing else displaced -> accept.
      List<PlacementDto> acceptLoader(
        BoardKey boardKey,
        PinId toolId,
        int x,
        int y,
      ) {
        return [
          PlacementDto(
            toolId: toolId.value,
            pinId: toolId.value,
            x: x,
            y: y,
            w: 1,
            h: 1,
          ),
        ];
      }

      await tester.pumpWidget(
        _harness(snapshot: snapshot, pushPreviewLoader: acceptLoader),
      );
      final gesture = await _dragOneColumnRight(tester);

      expect(find.byKey(_highlightKey), findsOneWidget);
      final footprint = tester.getRect(find.byKey(_highlightKey));
      final mount = tester.getCenter(
        find.byKey(const Key('board-canvas-mount-target')),
      );
      expect(mount, footprint.topLeft + PegMountMetrics.anchor(footprint.size));
      expect(
        find.descendant(
          of: find.byKey(_highlightKey),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      final decoration = _highlightDecoration(tester);
      expect(decoration.color, UpegTokens.dark.accent.withValues(alpha: 0.18));
      final border = decoration.border as Border;
      expect(border.top.color, UpegTokens.dark.accent);

      // Rect matches the hovered cell (col 1) and the dragged pin's own
      // 1x1 footprint — not the hovered cell's occupant (there is none).
      final positioned = tester.widget<Positioned>(
        find.ancestor(
          of: find.byKey(_highlightKey),
          matching: find.byType(Positioned),
        ),
      );
      expect(
        positioned.left,
        1 * (UpegSizing.pinCellWidth + UpegSizing.pinGap),
      );
      expect(positioned.top, PegMountMetrics.inset);
      expect(positioned.width, UpegSizing.pinCellWidth);
      expect(positioned.height, boardCanvasPinCellHeight);

      await gesture.up();
      await tester.pumpAndSettle();
    });

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      testWidgets(
        'should commit the previewed push when dropped on another pin with ${kind.name}',
        (tester) async {
          const snapshot = LayoutSnapshotDto(
            boardKey: 'dev',
            boardCols: 6,
            placements: [
              PlacementDto(
                toolId: 'fixture.a',
                pinId: 'pin.a',
                x: 0,
                y: 0,
                w: 1,
                h: 1,
              ),
              PlacementDto(
                toolId: 'fixture.a',
                pinId: 'pin.b',
                x: 1,
                y: 0,
                w: 1,
                h: 1,
              ),
            ],
          );
          // Moving pin.a into (1, 0) displaces the other instance to (2, 0).
          List<PlacementDto> pushLoader(
            BoardKey boardKey,
            PinId pinId,
            int x,
            int y,
          ) {
            return [
              PlacementDto(
                toolId: 'fixture.a',
                pinId: pinId.value,
                x: x,
                y: y,
                w: 1,
                h: 1,
              ),
              const PlacementDto(
                toolId: 'fixture.a',
                pinId: 'pin.b',
                x: 2,
                y: 0,
                w: 1,
                h: 1,
              ),
            ];
          }

          final board = _DropRobot(tester);
          await board.pumpBoard(snapshot, pushLoader);
          final gesture = await board.dragRight(pinId: 'pin.a', kind: kind);
          board.expectWarning(Icons.swap_horiz);
          await board.release(gesture);

          expect(board.moves, [
            (BoardKey.parse('dev'), PinId.parse('pin.a'), 1, 0),
          ]);
          board.expectNoHighlight();
        },
      );
    }

    testWidgets(
      'should warn and leave the pin in place when preview rejects the drop',
      (tester) async {
        const snapshot = LayoutSnapshotDto(
          boardKey: 'dev',
          boardCols: 6,
          placements: [
            PlacementDto(
              toolId: 'fixture.a',
              pinId: 'fixture.a',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
            ),
          ],
        );
        // Empty preview list == FRB rejected the anchor.
        List<PlacementDto> rejectLoader(
          BoardKey boardKey,
          PinId toolId,
          int x,
          int y,
        ) => const <PlacementDto>[];

        final board = _DropRobot(tester);
        await board.pumpBoard(snapshot, rejectLoader);
        final gesture = await board.dragRight();
        board.expectWarning(Icons.close);
        await board.release(gesture);

        expect(board.moves, isEmpty);
        board.expectNoHighlight();
      },
    );

    testWidgets(
      'should leave the pin in place when a drag returns to its original cell',
      (tester) async {
        const snapshot = LayoutSnapshotDto(
          boardKey: 'dev',
          boardCols: 6,
          placements: [
            PlacementDto(
              toolId: 'fixture.a',
              pinId: 'pin.a',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
            ),
          ],
        );
        final board = _DropRobot(tester);
        await board.pumpBoard(snapshot, singlePinMovePreview('fixture.a'));

        final gesture = await board.dragRight();
        await board.returnToOrigin(gesture);
        await board.release(gesture);

        expect(board.moves, isEmpty);
        board.expectNoHighlight();
      },
    );

    testWidgets('the_highlight_disappears_after_the_drop_completes', (
      tester,
    ) async {
      const snapshot = LayoutSnapshotDto(
        boardKey: 'dev',
        boardCols: 6,
        placements: [
          PlacementDto(
            toolId: 'fixture.a',
            pinId: 'fixture.a',
            x: 0,
            y: 0,
            w: 1,
            h: 1,
          ),
        ],
      );
      List<PlacementDto> acceptLoader(
        BoardKey boardKey,
        PinId toolId,
        int x,
        int y,
      ) {
        return [
          PlacementDto(
            toolId: toolId.value,
            pinId: toolId.value,
            x: x,
            y: y,
            w: 1,
            h: 1,
          ),
        ];
      }

      await tester.pumpWidget(
        _harness(snapshot: snapshot, pushPreviewLoader: acceptLoader),
      );
      final gesture = await _dragOneColumnRight(tester);
      expect(find.byKey(_highlightKey), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(_highlightKey), findsNothing);
    });

    testWidgets('the_highlight_disappears_after_a_drag_cancel', (tester) async {
      const snapshot = LayoutSnapshotDto(
        boardKey: 'dev',
        boardCols: 6,
        placements: [
          PlacementDto(
            toolId: 'fixture.a',
            pinId: 'fixture.a',
            x: 0,
            y: 0,
            w: 1,
            h: 1,
          ),
        ],
      );
      List<PlacementDto> acceptLoader(
        BoardKey boardKey,
        PinId toolId,
        int x,
        int y,
      ) {
        return [
          PlacementDto(
            toolId: toolId.value,
            pinId: toolId.value,
            x: x,
            y: y,
            w: 1,
            h: 1,
          ),
        ];
      }

      await tester.pumpWidget(
        _harness(snapshot: snapshot, pushPreviewLoader: acceptLoader),
      );
      final gesture = await _dragOneColumnRight(tester);
      expect(find.byKey(_highlightKey), findsOneWidget);

      await gesture.cancel();
      await tester.pumpAndSettle();

      expect(find.byKey(_highlightKey), findsNothing);
    });
  });

  group('BoardCanvas empty-cell mouse hover', () {
    testWidgets('hovering_an_empty_cell_shows_its_border', (tester) async {
      const snapshot = LayoutSnapshotDto(
        boardKey: 'dev',
        boardCols: 6,
        placements: [
          PlacementDto(
            toolId: 'fixture.a',
            pinId: 'fixture.a',
            x: 0,
            y: 0,
            w: 1,
            h: 1,
          ),
        ],
      );
      List<PlacementDto> loader(
        BoardKey boardKey,
        PinId toolId,
        int x,
        int y,
      ) => const <PlacementDto>[];

      await tester.pumpWidget(
        _harness(snapshot: snapshot, pushPreviewLoader: loader),
      );

      expect(find.byKey(_cellHoverKey), findsNothing);

      // Column 2 is empty (fixture.a occupies column 0 only).
      final emptyCellCenter =
          tester.getTopLeft(find.byType(Pin)) +
          Offset(
            2 * (UpegSizing.pinCellWidth + UpegSizing.pinGap) +
                UpegSizing.pinCellWidth / 2,
            boardCanvasPinCellHeight / 2,
          );

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(() => gesture.removePointer());
      await gesture.addPointer(location: emptyCellCenter);
      await tester.pump();

      expect(find.byKey(_cellHoverKey), findsOneWidget);

      // Moving off-canvas clears the affordance again.
      await gesture.moveTo(const Offset(-500, -500));
      await tester.pump();
      expect(find.byKey(_cellHoverKey), findsNothing);
    });
  });
}
