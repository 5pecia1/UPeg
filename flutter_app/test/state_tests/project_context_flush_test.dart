/// Draft saves resolve their storage namespace from the process context at
/// the moment they run. Every project context change therefore has to write
/// pending drafts first, while the old namespace is still active.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/state/inline_draft_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/project_context_provider.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';

import '../test_helpers/pegboard_selection_overrides.dart';

const _project = ProjectDefinition(
  root: '/project',
  name: 'Project',
  boardCount: 1,
  toolkits: [],
);
const _activation = ProjectActivation(project: _project);
final _pin = (BoardKey.parse('dev'), PinId.parse('pin-a'));
final _tool = ToolId.parse('text.pair');

/// Writes native-boundary calls into the same log as draft saves, so the
/// order between the two is observable.
final class _LoggingProjectApi implements ProjectContextApi {
  _LoggingProjectApi(this.log);

  final List<String> log;

  @override
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) async {
    log.add('open');
    return const ProjectOpened(_activation);
  }

  @override
  Future<ProjectDefinition?> current() async => null;

  @override
  Future<ProjectDefinition> validateRoot(String root) async => _project;

  @override
  Future<ProjectActivation> activate(String root) async {
    log.add('activate');
    return _activation;
  }

  @override
  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  }) async {
    log.add('setToolChoice');
    return _activation;
  }

  @override
  Future<void> close() async => log.add('close');
}

final class _ControlledOpenApi implements ProjectContextApi {
  final Completer<ProjectOpenResult> result = Completer<ProjectOpenResult>();
  @override
  Future<ProjectDefinition?> current() async => null;
  @override
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) => result.future;
  @override
  Future<ProjectDefinition> validateRoot(String root) =>
      throw UnimplementedError();
  @override
  Future<ProjectActivation> activate(String root) => throw UnimplementedError();
  @override
  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  }) => throw UnimplementedError();
  @override
  Future<void> close() => throw UnimplementedError();
}

/// A container whose store holds one unsaved edit (its save timer is pending).
ProviderContainer _containerWithPendingDraft(List<String> log) {
  final container = ProviderContainer(
    overrides: [
      ...pegboardSelectionOverrides(),
      projectContextApiProvider.overrideWithValue(_LoggingProjectApi(log)),
      pinDraftLoadProvider.overrideWithValue((_) => const []),
      pinDraftSaveProvider.overrideWithValue(
        (pin, _, _) => log.add('save ${pin.$2.value}'),
      ),
    ],
  );
  addTearDown(container.dispose);
  container
      .read(inlineDraftProvider)
      .set(
        _pin,
        ToolArgs.fromJsonObject(const <String, Object?>{'left': 'typed'}),
        toolId: _tool,
      );
  return container;
}

void main() {
  test(
    'failed draft save prevents a context change and retains the draft',
    () async {
      final log = <String>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          projectContextApiProvider.overrideWithValue(_LoggingProjectApi(log)),
          pinDraftLoadProvider.overrideWithValue((_) => const []),
          pinDraftSaveProvider.overrideWithValue(
            (_, _, _) => throw StateError('disk full'),
          ),
        ],
      );
      addTearDown(container.dispose);
      final draft = container.read(inlineDraftProvider);
      final args = ToolArgs.fromJsonObject(const {'value': 'unsaved'});
      draft.set(_pin, args, toolId: _tool);
      await expectLater(
        container.read(projectContextProvider.notifier).open('/project', {}),
        throwsStateError,
      );
      expect(log, isEmpty);
      expect(draft.read(_pin, toolId: _tool), args);
      expect(draft.hasSaveFailure(_pin), isTrue);
      expect(container.read(projectContextChangingProvider), isFalse);
    },
  );

  for (final mode in ['needs', 'failure', 'commit']) {
    test(
      'runs started during project open respect the resulting context: mode=$mode',
      () async {
        final commit = mode == 'commit';
        final api = _ControlledOpenApi();
        final saved = <String?>[];
        final container = ProviderContainer(
          overrides: [
            ...pegboardSelectionOverrides(),
            projectContextApiProvider.overrideWithValue(api),
            pinDraftLoadProvider.overrideWithValue((_) => const []),
            pinDraftSaveProvider.overrideWithValue((_, _, _) {}),
            lastOutcomePersistProvider.overrideWithValue(({
              required boardKey,
              required pinId,
              required toolId,
              required result,
              argsJson,
            }) {
              saved.add(result.primaryOutputId);
            }),
          ],
        );
        addTearDown(container.dispose);
        final outcomes = container.read(lastOutcomeProvider.notifier);
        final prior = outcomes.beginRun(_pin);
        final opening = container
            .read(projectContextProvider.notifier)
            .open('/project', {});
        await Future<void>.delayed(Duration.zero);
        final older = outcomes.beginRun(_pin);
        final newer = outcomes.beginRun(_pin);
        expect(
          outcomes.record(
            _pin,
            _tool,
            const CanonicalToolResult(
              ok: true,
              primaryOutputId: 'older',
              outputs: [],
            ),
            runToken: older,
          ),
          isFalse,
        );
        expect(
          outcomes.record(
            _pin,
            _tool,
            const CanonicalToolResult(
              ok: true,
              primaryOutputId: 'newer',
              outputs: [],
            ),
            runToken: newer,
          ),
          isFalse,
        );
        expect(saved, isEmpty);
        if (mode == 'failure') {
          api.result.completeError(StateError('open failed'));
          await expectLater(opening, throwsStateError);
        } else {
          api.result.complete(
            commit
                ? const ProjectOpened(_activation)
                : const ProjectNeedsChoices(_project),
          );
          await opening;
        }
        await outcomes.flushAll();
        expect(saved, commit ? isEmpty : ['newer']);
        expect(outcomes.isLatestRun(_pin, prior), isFalse);
        expect(outcomes.isLatestRun(_pin, newer), !commit);
        final accepted = outcomes.record(
          _pin,
          _tool,
          const CanonicalToolResult(
            ok: true,
            primaryOutputId: 'late',
            outputs: [],
          ),
          runToken: newer,
        );
        expect(accepted, !commit);
        if (!commit) {
          await outcomes.flushAll();
          expect(saved, ['newer', 'late']);
        }
      },
    );
  }

  test(
    'newest run finishing after an uncommitted transition wins over deferred older result',
    () async {
      final api = _ControlledOpenApi();
      final saved = <String?>[];
      final container = ProviderContainer(
        overrides: [
          ...pegboardSelectionOverrides(),
          projectContextApiProvider.overrideWithValue(api),
          pinDraftLoadProvider.overrideWithValue((_) => const []),
          pinDraftSaveProvider.overrideWithValue((_, _, _) {}),
          lastOutcomePersistProvider.overrideWithValue(({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) {
            saved.add(result.primaryOutputId);
          }),
        ],
      );
      addTearDown(container.dispose);
      final outcomes = container.read(lastOutcomeProvider.notifier);
      final opening = container
          .read(projectContextProvider.notifier)
          .open('/project', {});
      await Future<void>.delayed(Duration.zero);
      final older = outcomes.beginRun(_pin);
      outcomes.record(
        _pin,
        _tool,
        const CanonicalToolResult(
          ok: true,
          primaryOutputId: 'older',
          outputs: [],
        ),
        runToken: older,
      );
      final newer = outcomes.beginRun(_pin);
      api.result.complete(const ProjectNeedsChoices(_project));
      await opening;
      await outcomes.flushAll();
      expect(saved, isEmpty);
      expect(
        outcomes.record(
          _pin,
          _tool,
          const CanonicalToolResult(
            ok: true,
            primaryOutputId: 'newer',
            outputs: [],
          ),
          runToken: newer,
        ),
        isTrue,
      );
      await outcomes.flushAll();
      expect(saved, ['newer']);
    },
  );

  test('project change drains old writes and rejects late old runs', () async {
    final log = <String>[];
    final write = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        ...pegboardSelectionOverrides(),
        projectContextApiProvider.overrideWithValue(_LoggingProjectApi(log)),
        pinDraftLoadProvider.overrideWithValue((_) => const []),
        pinDraftSaveProvider.overrideWithValue((_, _, _) {}),
        lastOutcomePersistProvider.overrideWithValue(({
          required boardKey,
          required pinId,
          required toolId,
          required result,
          argsJson,
        }) async {
          log.add('write');
          await write.future;
          log.add('write done');
        }),
      ],
    );
    addTearDown(container.dispose);
    final outcomes = container.read(lastOutcomeProvider.notifier);
    final oldToken = outcomes.beginRun(_pin);
    outcomes.record(
      _pin,
      _tool,
      const CanonicalToolResult(ok: true, outputs: []),
      runToken: oldToken,
    );
    final switchFuture = container
        .read(projectContextProvider.notifier)
        .activate('/project');
    await Future<void>.delayed(Duration.zero);
    expect(log, ['write']);
    expect(
      outcomes.record(
        _pin,
        _tool,
        const CanonicalToolResult(ok: true, outputs: []),
        runToken: oldToken,
      ),
      isFalse,
    );
    await expectLater(
      container.read(projectContextProvider.notifier).close(),
      throwsStateError,
    );
    write.complete();
    await switchFuture;
    expect(log, ['write', 'write done', 'activate']);
    expect(
      outcomes.record(
        _pin,
        _tool,
        const CanonicalToolResult(ok: true, outputs: []),
        runToken: oldToken,
      ),
      isFalse,
    );
  });

  for (final fails in [false, true]) {
    test(
      'uncommitted open preserves a result finishing during the transition: failure=$fails',
      () async {
        final api = _ControlledOpenApi();
        var writes = 0;
        final container = ProviderContainer(
          overrides: [
            ...pegboardSelectionOverrides(),
            projectContextApiProvider.overrideWithValue(api),
            pinDraftLoadProvider.overrideWithValue((_) => const []),
            pinDraftSaveProvider.overrideWithValue((_, _, _) {}),
            lastOutcomePersistProvider.overrideWithValue(({
              required boardKey,
              required pinId,
              required toolId,
              required result,
              argsJson,
            }) {
              writes++;
            }),
          ],
        );
        addTearDown(container.dispose);
        final outcomes = container.read(lastOutcomeProvider.notifier);
        final token = outcomes.beginRun(_pin);
        final opening = container
            .read(projectContextProvider.notifier)
            .open('/project', {});
        await Future<void>.delayed(Duration.zero);
        expect(
          outcomes.record(
            _pin,
            _tool,
            const CanonicalToolResult(ok: true, outputs: []),
            runToken: token,
          ),
          isFalse,
        );
        expect(writes, 0);
        if (fails) {
          api.result.completeError(StateError('failed'));
          await expectLater(opening, throwsStateError);
        } else {
          api.result.complete(const ProjectNeedsChoices(_project));
          expect(await opening, isA<ProjectNeedsChoices>());
        }
        await outcomes.flushAll();
        expect(writes, 1);
        expect(outcomes.isLatestRun(_pin, token), isTrue);
      },
    );
  }

  group('ProjectContextNotifier draft flush', () {
    test('open saves pending drafts before the native call', () async {
      final log = <String>[];
      final container = _containerWithPendingDraft(log);
      final result = await container
          .read(projectContextProvider.notifier)
          .open('/project', {});
      expect(result, isA<ProjectOpened>());
      expect(log, ['save pin-a', 'open']);
    });
    test('activate_saves_pending_drafts_before_the_native_call', () async {
      final log = <String>[];
      final container = _containerWithPendingDraft(log);

      await container
          .read(projectContextProvider.notifier)
          .activate('/project');

      expect(log, ['save pin-a', 'activate']);
    });

    test('setToolChoice_saves_pending_drafts_before_the_native_call', () async {
      final log = <String>[];
      final container = _containerWithPendingDraft(log);

      await container
          .read(projectContextProvider.notifier)
          .setToolChoice(
            root: '/project',
            toolId: 'text.pair',
            choice: ProjectToolChoice.project,
          );

      expect(log, ['save pin-a', 'setToolChoice']);
    });

    test('close_saves_pending_drafts_before_the_native_call', () async {
      final log = <String>[];
      final container = _containerWithPendingDraft(log);

      await container.read(projectContextProvider.notifier).close();

      expect(log, ['save pin-a', 'close']);
    });
  });
}
