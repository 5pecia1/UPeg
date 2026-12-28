import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/keyboard.dart';
import 'package:upeg/src/rust/api/pegboard.dart' show BoardTagCountDto;
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/state/layout_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';

final _board = BoardKey.parse('dev');
final _first = (_board, PinId.parse('first-pin'));
final _second = (_board, PinId.parse('second-pin'));
final _tool = ToolId.parse('text.pair');

ProviderContainer makeContainer(List<Override> overrides) {
  final container = ProviderContainer(
    overrides: [
      lastOutcomePersistProvider.overrideWithValue(
        ({
          required boardKey,
          required pinId,
          required toolId,
          required result,
          argsJson,
        }) {},
      ),
      lastOutcomeLoadProvider.overrideWithValue((_, _) => null),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test(
    'pin removal cannot cross a project transition while waiting for a write',
    () async {
      final write = Completer<void>();
      var removed = false;
      final container = ProviderContainer(
        overrides: [
          lastOutcomeLoadProvider.overrideWithValue((_, _) => null),
          lastOutcomePersistProvider.overrideWithValue(
            ({
              required boardKey,
              required pinId,
              required toolId,
              required result,
              argsJson,
            }) => write.future,
          ),
          removePinMutatorProvider.overrideWithValue((_, _) => removed = true),
        ],
      );
      addTearDown(container.dispose);
      final outcomes = container.read(lastOutcomeProvider.notifier);
      outcomes.record(
        _first,
        _tool,
        const CanonicalToolResult(ok: true, outputs: []),
      );
      final removing = container.read(pegboardMutationsProvider).remove(_first);
      outcomes.beginContextChange();
      outcomes.endContextChange(committed: true);
      write.complete();
      await removing;
      expect(removed, isFalse);
    },
  );

  test('remove succeeds after an outcome write fails', () async {
    var removed = false;
    final container = ProviderContainer(
      overrides: [
        lastOutcomeLoadProvider.overrideWithValue((_, _) => null),
        lastOutcomePersistProvider.overrideWithValue(
          ({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) => throw StateError('quota'),
        ),
        removePinMutatorProvider.overrideWithValue((_, _) => removed = true),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(lastOutcomeProvider.notifier)
        .record(
          _first,
          _tool,
          const CanonicalToolResult(ok: true, outputs: []),
        );
    await container.read(pegboardMutationsProvider).remove(_first);
    expect(removed, isTrue);
    expect(container.read(pinLastOutcomeProvider(_first)), isNull);
  });

  test('pin mutation refreshes Board and union tag snapshots', () async {
    var pins = 1;
    final container = makeContainer([
      boardTagCountsLoaderProvider.overrideWithValue(
        (_) => [BoardTagCountDto(tag: 'all', count: pins)],
      ),
      addPinMutatorProvider.overrideWithValue((_, _) => 'added-${++pins}'),
    ]);
    expect(container.read(boardTagCountsProvider(_board)).single.count, 1);
    expect(container.read(boardTagCountsProvider(null)).single.count, 1);

    await container.read(pegboardMutationsProvider).add(_board, _tool);

    expect(container.read(boardTagCountsProvider(_board)).single.count, 2);
    expect(container.read(boardTagCountsProvider(null)).single.count, 2);
  });

  test('adding another placement refreshes the displayed tag count', () async {
    var count = 10;
    final container = makeContainer([
      boardTagCountLoaderProvider.overrideWithValue((_, _) => count),
      addPinMutatorProvider.overrideWithValue((_, _) => 'added-${++count}'),
    ]);
    final countProvider = countForBoardTagProvider((_board, const TagAll()));
    expect(container.read(countProvider), 10);
    await container.read(pegboardMutationsProvider).add(_board, _tool);
    expect(container.read(countProvider), 11);
  });

  test(
    'move reorder and span mutations forward exact pin and refresh',
    () async {
      final calls = <String>[];
      final container = makeContainer([
        movePinMutatorProvider.overrideWithValue(
          (b, p, x, y) => calls.add('move:${p.value}/$x/$y'),
        ),
        reorderPinMutatorProvider.overrideWithValue(
          (b, p, d) => calls.add('order:${p.value}'),
        ),
        setPinSpanMutatorProvider.overrideWithValue(
          (b, p, c, r) => calls.add('span:${p.value}/$c/$r'),
        ),
        clearPinSpanMutatorProvider.overrideWithValue(
          (b, p) => calls.add('clear:${p.value}'),
        ),
      ]);
      final mutations = container.read(pegboardMutationsProvider);
      await mutations.move(_second, anchorX: 3, anchorY: 2);
      await mutations.reorder(_second, OrderDirectionDto.next);
      await mutations.setSpan(_second, cols: 3, rows: 2);
      await mutations.clearSpan(_second);
      expect(calls, [
        'move:second-pin/3/2',
        'order:second-pin',
        'span:second-pin/3/2',
        'clear:second-pin',
      ]);
      expect(container.read(layoutRevisionProvider(_board)), 4);
    },
  );

  test('failed mutations do not bump revision', () async {
    final container = makeContainer([
      movePinMutatorProvider.overrideWithValue(
        (_, _, _, _) => throw StateError('bad move'),
      ),
    ]);
    await container
        .read(pegboardMutationsProvider)
        .move(_first, anchorX: 99, anchorY: 0);
    expect(container.read(layoutRevisionProvider(_board)), 0);
  });

  test('remove clears only its successful pin outcome', () async {
    final removed = <String>[];
    final container = makeContainer([
      removePinMutatorProvider.overrideWithValue(
        (b, p) => removed.add(p.value),
      ),
    ]);
    const result = CanonicalToolResult(ok: true, outputs: []);
    container.read(lastOutcomeProvider.notifier)
      ..record(_first, _tool, result)
      ..record(_second, _tool, result);
    await container.read(pegboardMutationsProvider).remove(_first);
    expect(removed, ['first-pin']);
    expect(container.read(pinLastOutcomeProvider(_first)), isNull);
    expect(
      container.read(pinLastOutcomeProvider(_second)),
      isA<FreshOutcome>(),
    );
  });

  test('failed remove retains both outcomes and revision', () async {
    final container = makeContainer([
      removePinMutatorProvider.overrideWithValue(
        (_, _) => throw StateError('bad remove'),
      ),
    ]);
    const result = CanonicalToolResult(ok: true, outputs: []);
    container.read(lastOutcomeProvider.notifier)
      ..record(_first, _tool, result)
      ..record(_second, _tool, result);
    await container.read(pegboardMutationsProvider).remove(_first);
    expect(container.read(pinLastOutcomeProvider(_first)), isA<FreshOutcome>());
    expect(
      container.read(pinLastOutcomeProvider(_second)),
      isA<FreshOutcome>(),
    );
    expect(container.read(layoutRevisionProvider(_board)), 0);
  });
}
