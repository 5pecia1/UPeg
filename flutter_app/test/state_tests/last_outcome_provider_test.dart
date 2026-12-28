import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/last_outcomes.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/current_board_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/state/inline_draft_provider.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';
import '../test_helpers/pegboard_selection_overrides.dart';

const _ok = CanonicalToolResult(ok: true, outputs: []);
const _failure = CanonicalToolResult(ok: false, outputs: []);
final _board = BoardKey.parse('dev');
final _first = (_board, PinId.parse('pin-a'));
final _second = (_board, PinId.parse('pin-b'));
final _otherBoard = BoardKey.parse('other');
final _otherPin = (_otherBoard, PinId.parse('pin-c'));
final _tool = ToolId.parse('text.pair');

LastOutcomeDto _row(
  String pinId,
  CanonicalToolResult result, {
  String? argsJson,
  int at = 7,
}) => LastOutcomeDto(
  pinId: pinId,
  toolId: _tool.value,
  argsJson: argsJson,
  result: result,
  truncated: true,
  updatedAtMs: at,
);

ProviderContainer makeContainer({
  List<LastOutcomeDto> Function(String)? load,
  void Function(String, String, String, CanonicalToolResult, String?)? persist,
}) {
  final container = ProviderContainer(
    overrides: [
      ...pegboardSelectionOverrides(),
      lastOutcomeLoadProvider.overrideWithValue(
        (board, pin) => (load?.call(board) ?? [])
            .where((row) => row.pinId == pin)
            .firstOrNull,
      ),
      lastOutcomePersistProvider.overrideWithValue(
        ({
          required boardKey,
          required pinId,
          required toolId,
          required result,
          argsJson,
        }) => persist?.call(boardKey, pinId, toolId, result, argsJson),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test(
    'synchronous reentrant record keeps same-pin writes serialized',
    () async {
      final gate = Completer<void>();
      final calls = <String?>[];
      var active = 0;
      var maxActive = 0;
      late LastOutcomeNotifier notifier;
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          lastOutcomeLoadProvider.overrideWithValue((_, _) => null),
          lastOutcomePersistProvider.overrideWithValue(({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) {
            calls.add(result.primaryOutputId);
            active++;
            if (active > maxActive) maxActive = active;
            if (result.primaryOutputId == 'first') {
              notifier.record(
                _first,
                _tool,
                const CanonicalToolResult(
                  ok: true,
                  primaryOutputId: 'second',
                  outputs: [],
                ),
              );
              return gate.future.whenComplete(() => active--);
            }
            active--;
          }),
        ],
      );
      addTearDown(container.dispose);
      notifier = container.read(lastOutcomeProvider.notifier);
      notifier.record(
        _first,
        _tool,
        const CanonicalToolResult(
          ok: true,
          primaryOutputId: 'first',
          outputs: [],
        ),
      );
      expect(calls, ['first']);
      expect(maxActive, 1);
      gate.complete();
      await notifier.flushAll();
      expect(calls, ['first', 'second']);
      expect(maxActive, 1);
    },
  );

  test(
    'a write arriving between drain completion and cleanup is persisted',
    () async {
      final gate = Completer<void>();
      final calls = <String?>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          lastOutcomeLoadProvider.overrideWithValue((_, _) => null),
          lastOutcomePersistProvider.overrideWithValue(({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) async {
            calls.add(result.primaryOutputId);
            if (calls.length == 1) await gate.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(lastOutcomeProvider.notifier);
      var scheduled = false;
      container.listen(lastOutcomeProvider, (_, next) {
        final value = next[_first];
        if (!scheduled &&
            value is FreshOutcome &&
            value.persisted == true &&
            value.result.primaryOutputId == 'first') {
          scheduled = true;
          scheduleMicrotask(
            () => notifier.record(
              _first,
              _tool,
              const CanonicalToolResult(
                ok: true,
                primaryOutputId: 'second',
                outputs: [],
              ),
            ),
          );
        }
      });
      notifier.record(
        _first,
        _tool,
        const CanonicalToolResult(
          ok: true,
          primaryOutputId: 'first',
          outputs: [],
        ),
      );
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      await notifier.flushAll();
      expect(calls, ['first', 'second']);
      expect(
        (container.read(lastOutcomeProvider)[_first] as FreshOutcome).persisted,
        isTrue,
      );
    },
  );

  test('one failed load is isolated and only retries explicitly', () async {
    var calls = 0;
    var fail = true;
    final container = ProviderContainer(
      overrides: [
        ...pegboardSelectionOverrides(),
        lastOutcomeLoadProvider.overrideWithValue((board, pin) {
          calls++;
          if (pin == _first.$2.value && fail) throw StateError('read failure');
          return null;
        }),
      ],
    );
    addTearDown(container.dispose);
    final first = container.listen(
      pinOutcomeLoadFailureProvider(_first),
      (_, _) {},
    );
    final second = container.listen(
      pinOutcomeLoadFailureProvider(_second),
      (_, _) {},
    );
    final notifier = container.read(lastOutcomeProvider.notifier);
    notifier.ensurePinHydrated(_first);
    notifier.ensurePinHydrated(_second);
    await Future<void>.delayed(Duration.zero);
    expect(first.read(), isTrue);
    expect(second.read(), isFalse);
    notifier.ensurePinHydrated(_first);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 2);
    fail = false;
    notifier.retryPinLoad(_first);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 3);
    expect(first.read(), isFalse);
  });

  test(
    'writes for the same pin stay ordered while newer result stays visible',
    () async {
      final first = Completer<void>();
      final calls = <CanonicalToolResult>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          lastOutcomeLoadProvider.overrideWithValue((_, _) => null),
          lastOutcomePersistProvider.overrideWithValue(({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) async {
            calls.add(result);
            if (calls.length == 1) await first.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(lastOutcomeProvider.notifier);
      notifier.record(_first, _tool, _ok);
      notifier.record(_first, _tool, _failure);
      await Future<void>.delayed(Duration.zero);
      expect(calls, [_ok]);
      expect(container.read(lastOutcomeProvider)[_first]!.result, _failure);
      notifier.record(_first, _tool, _ok);
      first.complete();
      await notifier.flushAll();
      expect(calls, [_ok, _ok]);
      expect(
        (container.read(lastOutcomeProvider)[_first] as FreshOutcome).persisted,
        isTrue,
      );
    },
  );

  test(
    'stale load cannot overwrite the new request for a recreated pin',
    () async {
      final pending = <Completer<LastOutcomeDto?>>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          lastOutcomeLoadProvider.overrideWithValue((_, _) {
            final c = Completer<LastOutcomeDto?>();
            pending.add(c);
            return c.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(lastOutcomeProvider.notifier);
      notifier.ensurePinHydrated(_first);
      notifier.clear(_first);
      notifier.ensurePinHydrated(_first);
      pending.first.complete(_row('pin-a', _ok));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(lastOutcomeProvider)[_first], isNull);
      pending.last.complete(_row('pin-a', _failure));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(lastOutcomeProvider)[_first]!.result, _failure);
    },
  );

  test(
    'board switch drops restored results and reloads updated values on return',
    () async {
      var result = _ok;
      final container = makeContainer(load: (_) => [_row('pin-a', result)]);
      final board = container.read(currentBoardKeyProvider.notifier);
      board.select(_board);
      final outcomes = container.read(lastOutcomeProvider.notifier);
      outcomes.ensurePinHydrated(_first);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(lastOutcomeProvider)[_first]!.result, _ok);
      board.select(_otherBoard);
      expect(container.read(lastOutcomeProvider).containsKey(_first), isFalse);
      result = _failure;
      board.select(_board);
      outcomes.ensurePinHydrated(_first);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(lastOutcomeProvider)[_first]!.result, _failure);
    },
  );

  test('should retain metadata outcome only in memory', () {
    var writes = 0;
    final metadataTool = ToolId.parse(fileMetadataToolId);
    final container = makeContainer(
      load: (_) => [
        LastOutcomeDto(
          pinId: _first.$2.value,
          toolId: metadataTool.value,
          result: _ok,
          truncated: false,
          updatedAtMs: 7,
        ),
      ],
      persist: (_, _, _, _, _) => writes++,
    );
    final notifier = container.read(lastOutcomeProvider.notifier);
    notifier.hydrateForBoard(_board);
    expect(container.read(pinLastOutcomeProvider(_first)), isNull);
    notifier.record(_first, metadataTool, _ok);
    expect(container.read(pinLastOutcomeProvider(_first)), isA<FreshOutcome>());
    expect(writes, 0);
    expect(
      (container.read(pinLastOutcomeProvider(_first)) as FreshOutcome)
          .persisted,
      isNull,
    );
  });

  test(
    'record persists both duplicate pins and clear isolates a sibling',
    () async {
      final writes = <(String, CanonicalToolResult)>[];
      final container = makeContainer(
        persist: (b, p, t, result, _) => writes.add(('$b/$p/$t', result)),
      );
      final notifier = container.read(lastOutcomeProvider.notifier)
        ..record(_first, _tool, _ok)
        ..record(_second, _tool, _failure);
      expect(
        container.read(pinLastOutcomeProvider(_first)),
        isA<FreshOutcome>(),
      );
      expect(container.read(pinLastOutcomeProvider(_second))!.result, _failure);
      notifier.clear(_first);
      expect(container.read(pinLastOutcomeProvider(_first)), isNull);
      expect(
        container.read(pinLastOutcomeProvider(_second)),
        isA<FreshOutcome>(),
      );
      await container.read(lastOutcomeProvider.notifier).flushAll();
      expect(writes, [
        ('dev/pin-a/text.pair', _ok),
        ('dev/pin-b/text.pair', _failure),
      ]);
    },
  );

  test(
    'record replaces only its own pin and persists failure outcomes',
    () async {
      final writes = <(String, CanonicalToolResult)>[];
      final container = makeContainer(
        persist: (b, p, t, result, _) => writes.add(('$b/$p/$t', result)),
      );
      container.read(lastOutcomeProvider.notifier)
        ..record(_first, _tool, _ok)
        ..record(_second, _tool, _ok)
        ..record(_first, _tool, _failure);

      expect(container.read(pinLastOutcomeProvider(_first))!.result, _failure);
      expect(container.read(pinLastOutcomeProvider(_second))!.result, _ok);
      await container.read(lastOutcomeProvider.notifier).flushAll();
      expect(writes, [
        ('dev/pin-a/text.pair', _ok),
        ('dev/pin-b/text.pair', _ok),
        ('dev/pin-a/text.pair', _failure),
      ]);
    },
  );

  test('persistence failure leaves the fresh result in memory', () {
    final container = makeContainer(
      persist: (_, _, _, _, _) => throw StateError('store unavailable'),
    );
    container.read(lastOutcomeProvider.notifier).record(_first, _tool, _ok);
    expect(container.read(pinLastOutcomeProvider(_first)), isA<FreshOutcome>());
  });

  test(
    'outcome captures the run args separately from the edited draft',
    () async {
      String? savedArgsJson;
      final container = makeContainer(
        persist: (_, _, _, _, argsJson) => savedArgsJson = argsJson,
      );
      final drafts = InlineDraftStore(load: (_) => const []);
      addTearDown(drafts.dispose);
      final runArgs = ToolArgs.fromJsonObject(const <String, Object?>{
        'value': 'the input that ran',
      });
      final currentDraft = ToolArgs.fromJsonObject(const <String, Object?>{
        'value': 'newer unfinished edit',
      });
      drafts.set(_first, runArgs, toolId: _tool);

      container
          .read(lastOutcomeProvider.notifier)
          .record(_first, _tool, _ok, args: runArgs);
      drafts.set(_first, currentDraft, toolId: _tool);

      final fresh =
          container.read(pinLastOutcomeProvider(_first))! as FreshOutcome;
      expect(fresh.args, runArgs);
      expect(drafts.read(_first, toolId: _tool), currentDraft);
      await container.read(lastOutcomeProvider.notifier).flushAll();
      expect(savedArgsJson, runArgs.encodeJson());
    },
  );

  test('failed outcome persistence can be retried with its run args', () async {
    var shouldFail = true;
    String? savedArgsJson;
    final runArgs = ToolArgs.fromJsonObject(const <String, Object?>{
      'input': 'unfinished numeric text: -',
    });
    final container = makeContainer(
      persist: (_, _, _, _, argsJson) {
        if (shouldFail) throw StateError('store unavailable');
        savedArgsJson = argsJson;
      },
    );
    final notifier = container.read(lastOutcomeProvider.notifier);

    expect(notifier.record(_first, _tool, _ok, args: runArgs), isTrue);
    await expectLater(notifier.flushAll(), throwsStateError);
    final failed =
        container.read(pinLastOutcomeProvider(_first))! as FreshOutcome;
    expect(failed.persisted, isFalse);
    expect(failed.args, runArgs);

    shouldFail = false;
    notifier.retry(_first, _tool);
    await notifier.flushAll();

    final retried =
        container.read(pinLastOutcomeProvider(_first))! as FreshOutcome;
    expect(retried.persisted, isTrue);
    expect(retried.args, runArgs);
    expect(savedArgsJson, runArgs.encodeJson());
  });

  test('a stale earlier run cannot overwrite a newer completion', () {
    final container = makeContainer();
    final notifier = container.read(lastOutcomeProvider.notifier);
    final olderToken = notifier.beginRun(_first);
    final newerToken = notifier.beginRun(_first);

    expect(
      notifier.record(_first, _tool, _failure, runToken: newerToken),
      isTrue,
    );
    expect(notifier.record(_first, _tool, _ok, runToken: olderToken), isFalse);
    expect(container.read(pinLastOutcomeProvider(_first))!.result, _failure);
  });

  test('clearing a pin invalidates its in-flight completion', () {
    final container = makeContainer();
    final notifier = container.read(lastOutcomeProvider.notifier);
    final runToken = notifier.beginRun(_first);

    notifier.clear(_first);

    expect(notifier.record(_first, _tool, _ok, runToken: runToken), isFalse);
    expect(container.read(pinLastOutcomeProvider(_first)), isNull);
  });

  test('clearing a board invalidates its runs and preserves other boards', () {
    final container = makeContainer();
    final notifier = container.read(lastOutcomeProvider.notifier);
    final runToken = notifier.beginRun(_first);
    notifier.record(_otherPin, _tool, _failure);

    notifier.clearBoard(_board);

    expect(notifier.record(_first, _tool, _ok, runToken: runToken), isFalse);
    expect(container.read(pinLastOutcomeProvider(_first)), isNull);
    expect(container.read(pinLastOutcomeProvider(_otherPin))!.result, _failure);
  });

  test(
    'hydrates valid board rows as restored while fresh entries win',
    () async {
      const restoredArgsJson = '{"input":"-"}';
      final row = _row('pin-a', _ok, argsJson: restoredArgsJson);
      final container = makeContainer(load: (_) => [row]);
      container.read(lastOutcomeProvider.notifier).ensurePinHydrated(_first);
      await Future<void>.delayed(Duration.zero);
      final restored =
          container.read(pinLastOutcomeProvider(_first)) as RestoredOutcome;
      expect(restored.result, _ok);
      expect(
        restored.args,
        ToolArgs.fromJsonObject(const <String, Object?>{'input': '-'}),
      );
      expect(restored.truncated, isTrue);
      expect(restored.updatedAt.millisecondsSinceEpoch, 7);
      container
          .read(lastOutcomeProvider.notifier)
          .record(_first, _tool, _failure);
      container.read(lastOutcomeProvider.notifier).hydrateForBoard(_board);
      expect(container.read(pinLastOutcomeProvider(_first))!.result, _failure);
    },
  );

  test(
    'board hydration skips malformed rows and preserves other-board state',
    () async {
      final good = _row('pin-b', _ok);
      final bad = _row(' padded ', _ok);
      final container = makeContainer(
        load: (board) => switch (board) {
          'dev' => [good, bad],
          'other' => [_row('pin-c', _failure)],
          _ => const [],
        },
      );
      container.read(lastOutcomeProvider.notifier).ensurePinHydrated(_second);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(pinLastOutcomeProvider(_second)),
        isA<RestoredOutcome>(),
      );
      expect(container.read(lastOutcomeProvider).length, 1);
      container.read(lastOutcomeProvider.notifier).ensurePinHydrated(_otherPin);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(pinLastOutcomeProvider(_second)),
        isA<RestoredOutcome>(),
      );
      expect(
        container.read(pinLastOutcomeProvider(_otherPin))!.result,
        _failure,
      );
    },
  );

  test('board switching keeps session-fresh outcomes on both boards', () {
    final container = makeContainer(
      load: (board) => board == 'dev'
          ? [_row('pin-a', _failure)]
          : [_row('pin-c', _failure)],
    );
    final notifier = container.read(lastOutcomeProvider.notifier)
      ..record(_first, _tool, _ok)
      ..record(_otherPin, _tool, _ok);
    notifier.hydrateForBoard(_board);
    notifier.hydrateForBoard(_otherBoard);
    expect(container.read(pinLastOutcomeProvider(_first))!.result, _ok);
    expect(container.read(pinLastOutcomeProvider(_otherPin))!.result, _ok);
  });

  test(
    'an empty complete snapshot removes only that board restored rows',
    () async {
      var rows = <LastOutcomeDto>[_row('pin-a', _ok)];
      final container = makeContainer(load: (_) => rows);
      final notifier = container.read(lastOutcomeProvider.notifier);
      notifier.ensurePinHydrated(_first);
      await Future<void>.delayed(Duration.zero);
      notifier.record(_second, _tool, _failure);
      notifier.record(_otherPin, _tool, _ok);
      rows = [];
      notifier.hydrateForBoard(_board);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pinLastOutcomeProvider(_first)), isNull);
      expect(
        container.read(pinLastOutcomeProvider(_second)),
        isA<FreshOutcome>(),
      );
      expect(
        container.read(pinLastOutcomeProvider(_otherPin)),
        isA<FreshOutcome>(),
      );
    },
  );

  test('load failure preserves cached outcomes', () async {
    var fail = false;
    final container = makeContainer(
      load: (_) =>
          fail ? throw StateError('store unavailable') : [_row('pin-a', _ok)],
    );
    final notifier = container.read(lastOutcomeProvider.notifier);
    notifier.ensurePinHydrated(_first);
    await Future<void>.delayed(Duration.zero);
    fail = true;
    notifier.hydrateForBoard(_board);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(pinLastOutcomeProvider(_first)),
      isA<RestoredOutcome>(),
    );
  });

  test('selected board hydrates when the notifier is first built', () async {
    final container = makeContainer(load: (_) => [_row('pin-a', _ok)]);
    container.read(currentBoardKeyProvider.notifier).select(_board);
    container.read(lastOutcomeProvider.notifier).ensurePinHydrated(_first);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(pinLastOutcomeProvider(_first)),
      isA<RestoredOutcome>(),
    );
  });

  test('a board selection hydrates while the notifier is alive', () async {
    final container = makeContainer(load: (_) => [_row('pin-a', _ok)]);
    container.read(lastOutcomeProvider);
    container.read(currentBoardKeyProvider.notifier).select(_board);
    container.read(lastOutcomeProvider.notifier).ensurePinHydrated(_first);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(pinLastOutcomeProvider(_first)),
      isA<RestoredOutcome>(),
    );
  });
}
