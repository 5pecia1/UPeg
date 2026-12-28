/// Unit tests for the shared quit-request pipeline behind keyboard `q`
/// and the intercepted OS close (X) button. The pipeline is pure
/// orchestration — confirm, draft-flush, and quit effects are injected — so
/// the interception decision is verifiable without any platform channel.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/identity.dart';
import 'package:upeg/src/platform/app_lifecycle.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';

import '../test_helpers/pegboard_selection_overrides.dart';

void main() {
  group('runQuitRequest', () {
    test('does_not_quit_before_confirmation', () async {
      var quitCalls = 0;
      await runQuitRequest(
        confirm: () async => false,
        quit: () async {
          quitCalls += 1;
        },
      );
      expect(quitCalls, 0);
    });

    test('quit_is_called_exactly_once_when_confirmed', () async {
      var quitCalls = 0;
      await runQuitRequest(
        confirm: () async => true,
        quit: () async {
          quitCalls += 1;
        },
      );
      expect(quitCalls, 1);
    });

    test(
      'a_confirmed_X_close_goes_through_shutdown_then_closes_the_window',
      () async {
        final calls = <String>[];
        await runQuitRequest(
          confirm: () async => true,
          quit: () => runAppQuit(
            shutdown: () => calls.add('shutdown'),
            closeWindow: () async => calls.add('destroy'),
          ),
        );
        // Lock/discovery cleanup (shutdown) must precede the window
        // teardown — the X button can never bypass it.
        expect(calls, ['shutdown', 'destroy']);
      },
    );

    test(
      'when_confirm_is_denied_there_is_no_shutdown_or_window_close',
      () async {
        final calls = <String>[];
        await runQuitRequest(
          confirm: () async => false,
          quit: () => runAppQuit(
            shutdown: () => calls.add('shutdown'),
            closeWindow: () async => calls.add('destroy'),
          ),
        );
        expect(calls, isEmpty);
      },
    );
  });

  group('runQuitWithDraftFlush', () {
    test(
      'outcome flush leaves an unused outcome provider uninitialized',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await container.read(flushPendingOutcomesProvider)();
        expect(container.exists(lastOutcomeProvider), isFalse);
      },
    );

    test('failed outcome storage does not prevent a later quit', () async {
      final writes = <Completer<void>>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          lastOutcomePersistProvider.overrideWithValue(({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) {
            final write = Completer<void>();
            writes.add(write);
            return write.future;
          }),
        ],
      );
      addTearDown(container.dispose);
      final outcomes = container.read(lastOutcomeProvider.notifier);
      final pin = (BoardKey.parse('dev'), PinId.parse('pin-a'));
      final tool = ToolId.parse('text.pair');
      outcomes.record(
        pin,
        tool,
        const CanonicalToolResult(ok: true, outputs: []),
      );
      final flush = Provider<Future<void> Function()>(
        (ref) =>
            () => flushPendingOutcomes(ref),
      );
      var quits = 0;
      Future<void> quit() => runQuitWithDraftFlush(
        flushDrafts: () {},
        flushOutcomes: container.read(flush),
        quit: () async => quits++,
      );
      final first = quit();
      writes[0].completeError(StateError('disk unavailable'));
      await first;
      expect(quits, 1);
      outcomes.retry(pin, tool);
      final second = quit();
      writes[1].complete();
      await second;
      expect(quits, 2);
    });

    test(
      'waits for the pending outcome before shutdown and window close',
      () async {
        final write = Completer<void>();
        final calls = <String>[];
        final container = ProviderContainer(
          overrides: [
            ...pegboardSelectionOverrides(),
            lastOutcomePersistProvider.overrideWithValue(
              ({
                required boardKey,
                required pinId,
                required toolId,
                required result,
                argsJson,
              }) => write.future,
            ),
          ],
        );
        addTearDown(container.dispose);
        container
            .read(lastOutcomeProvider.notifier)
            .record(
              (BoardKey.parse('dev'), PinId.parse('pin-a')),
              ToolId.parse('text.pair'),
              const CanonicalToolResult(ok: true, outputs: []),
            );
        final flush = Provider<Future<void> Function()>(
          (ref) =>
              () => flushPendingOutcomes(ref),
        );
        final quitting = runQuitWithDraftFlush(
          flushDrafts: () => calls.add('drafts'),
          flushOutcomes: container.read(flush),
          quit: () => runAppQuit(
            shutdown: () => calls.add('shutdown'),
            closeWindow: () async => calls.add('destroy'),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(calls, ['drafts']);
        write.complete();
        await quitting;
        expect(calls, ['drafts', 'shutdown', 'destroy']);
      },
    );

    test('flushes_pending_drafts_before_the_quit_effects_run', () async {
      final calls = <String>[];
      await runQuitWithDraftFlush(
        flushDrafts: () => calls.add('flush'),
        quit: () => runAppQuit(
          shutdown: () => calls.add('shutdown'),
          closeWindow: () async => calls.add('destroy'),
        ),
      );
      // Drafts are written before the instance lock is released.
      expect(calls, ['flush', 'shutdown', 'destroy']);
    });

    test('a_denied_confirm_flushes_nothing', () async {
      final calls = <String>[];
      await runQuitRequest(
        confirm: () async => false,
        quit: () => runQuitWithDraftFlush(
          flushDrafts: () => calls.add('flush'),
          quit: () async => calls.add('quit'),
        ),
      );
      expect(calls, isEmpty);
    });
  });
}
