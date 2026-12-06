/// External readiness behavior in the shared expanded-modal run funnel.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/features/host_attach/attach_client.dart';
import 'package:upeg/src/features/host_attach/host_attach_config.dart';
import 'package:upeg/src/features/host_attach/host_attach_config_provider.dart';
import 'package:upeg/src/features/host_attach/host_attach_dispatch_provider.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/pages/expanded_modal_page.dart';
import 'package:upeg/src/rust/api/readiness.dart';
import 'package:upeg/src/rust/api/capability.dart';
import 'package:upeg/src/rust/api/pegboard.dart'
    show LayoutSnapshotDto, PlacementDto;
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tools/input_field.dart';
import 'package:upeg/src/rust/canonical_tool_result_view.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/dispatch_stream_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/state/inline_draft_provider.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/primary_button.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';
import 'package:upeg/src/widgets/external_readiness_guidance.dart';
import 'package:upeg/src/widgets/host_pairing_button.dart';

import '../test_helpers/dispatch_stream_fixture.dart';
import '../test_helpers/i18n_test_catalog.dart';
import '../test_helpers/tool_fixture.dart';

const ExternalReadinessDto _missing = ExternalReadinessDto(
  status: ExternalReadinessStatusDto.missingExecutable,
  platform: 'linux',
  command: 'upeg_setup_probe',
  instructions: 'Install the test probe.',
  installCommands: ['apt install upeg-setup-probe'],
);

const ExternalReadinessDto _ready = ExternalReadinessDto(
  status: ExternalReadinessStatusDto.ready,
  platform: 'linux',
  installCommands: [],
);

const ExternalReadinessDto _unchecked = ExternalReadinessDto(
  status: ExternalReadinessStatusDto.uncheckedCredentialPath,
  platform: 'linux',
  command: 'credential-tool',
  installCommands: [],
);

CanonicalToolResult _result(String value) => CanonicalToolResult(
  ok: true,
  primaryOutputId: 'result',
  outputs: <CanonicalOutputEntry>[
    CanonicalOutputEntry(
      id: 'result',
      label: 'Result',
      kind: 'string',
      value: CanonicalOutputValue.string(value: value),
    ),
  ],
);

final ToolDto _externalTool = fixtureToolDto(
  id: 'setup.echo',
  label: 'Setup echo',
  invoker: InvokerDto.external_,
  inputFields: const [
    InputFieldDto(
      key: 'message',
      label: 'Message',
      fieldType: InputFieldType.text(),
      required_: true,
    ),
  ],
);

final class _SeededBoard extends CurrentBoardNotifier {
  @override
  BoardKey? build() => BoardKey.parse('dev');
}

final class _MemoryStore implements HostAttachStore {
  HostAttachConfig config = const HostAttachConfig(
    baseUrl: 'http://host',
    token: 'token',
  );

  @override
  HostAttachConfig read() => config;

  @override
  void write(HostAttachConfig config) => this.config = config;
}

final class _AttachRecorder implements AttachClient {
  _AttachRecorder(
    this.inspections, {
    this.dispatchResult = const AttachDispatchOk(
      CanonicalToolResult(ok: true, outputs: []),
    ),
    this.dispatchResults,
  });

  final List<AttachReadinessResult> inspections;
  final AttachDispatchResult dispatchResult;
  final List<AttachDispatchResult>? dispatchResults;
  int inspectionCalls = 0;
  int dispatchCalls = 0;
  ToolArgs? lastArgs;

  @override
  Future<HealthzResult> checkHealth() async =>
      const HealthzOk(name: 'upeg', version: '1');

  @override
  Future<AttachListResult> listTools() async => const AttachListOk([]);

  @override
  Future<AttachReadinessResult> inspectReadiness({
    required ToolId toolId,
    String? boardKey,
  }) async {
    final index = inspectionCalls.clamp(0, inspections.length - 1);
    inspectionCalls += 1;
    return inspections[index];
  }

  @override
  Future<AttachDispatchResult> dispatch({
    required ToolId toolId,
    required ToolArgs args,
    String? boardKey,
  }) async {
    final callIndex = dispatchCalls;
    dispatchCalls += 1;
    lastArgs = args;
    return dispatchResults?[callIndex] ?? dispatchResult;
  }
}

final class _ExternalModalRobot {
  const _ExternalModalRobot(this.tester);

  final WidgetTester tester;

  Future<void> enterMessage(String value) async {
    await tester.enterText(find.byKey(const Key('field-message')), value);
    await tester.pump();
  }

  Future<void> recheck() async {
    await tester.tap(find.byKey(externalReadinessRecheckKey));
    await tester.pumpAndSettle();
  }

  Future<void> run() async {
    final button = find.byKey(const Key('expanded-modal-run-btn'));
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  void expectSetupVisible() {
    expect(find.byKey(externalReadinessGuidanceKey), findsOneWidget);
    expect(find.text('Install the test probe.'), findsOneWidget);
  }

  void expectSetupNotVisible() {
    expect(find.byKey(externalReadinessGuidanceKey), findsNothing);
    expect(find.text('Install the test probe.'), findsNothing);
  }

  void expectRunEnabled(bool enabled) {
    final button = tester.widget<ExpandedModalPrimaryButton>(
      find.byKey(const Key('expanded-modal-run-btn')),
    );
    expect(button.enabled, enabled);
  }
}

Future<void> _pump(
  WidgetTester tester,
  _AttachRecorder client, {
  ToolDto? tool,
  _MemoryStore? store,
  bool supported = false,
  ToolkitDispatch? webDispatch,
}) async {
  final selectedTool = tool ?? _externalTool;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...i18nTestOverrides,
        pinDraftLoadProvider.overrideWithValue((_) => const []),
        pinDraftSaveProvider.overrideWithValue((pin, tool, args) {}),
        isWasmRuntimeProvider.overrideWithValue(true),
        hostAttachStoreProvider.overrideWithValue(store ?? _MemoryStore()),
        toolCapabilityFnProvider.overrideWithValue(
          (_) => supported
              ? const DispatchCapabilityDto.supported()
              : const DispatchCapabilityDto.unsupported(
                  reason: UnsupportedReasonDto.nativeOnlyTool,
                ),
        ),
        attachClientProvider.overrideWithValue(client),
        if (webDispatch != null)
          toolkitDispatchProvider.overrideWithValue(webDispatch),
        currentBoardKeyProvider.overrideWith(_SeededBoard.new),
        lastOutcomeLoadProvider.overrideWithValue((_) => const []),
        lastOutcomePersistProvider.overrideWithValue(
          ({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) {},
        ),
        toolsLoaderProvider.overrideWithValue(() => [selectedTool]),
        dispatchStreamFnProvider.overrideWithValue(
          stubDispatchStream(
            ({required toolId, required args, required approve}) async =>
                throw StateError('remote External used local dispatch'),
          ),
        ),
      ],
      child: MaterialApp(
        theme: UpegTheme.darkTheme(),
        home: ExpandedModalPage(tool: selectedTool),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ProviderContainer _duplicatePinContainer(_AttachRecorder client) =>
    ProviderContainer(
      overrides: [
        ...i18nTestOverrides,
        pinDraftLoadProvider.overrideWithValue((_) => const []),
        pinDraftSaveProvider.overrideWithValue((pin, tool, args) {}),
        isWasmRuntimeProvider.overrideWithValue(true),
        hostAttachStoreProvider.overrideWithValue(_MemoryStore()),
        attachClientProvider.overrideWithValue(client),
        currentBoardKeyProvider.overrideWith(_SeededBoard.new),
        layoutLoaderProvider.overrideWithValue(
          (_) => const LayoutSnapshotDto(
            boardKey: 'dev',
            boardCols: 6,
            placements: <PlacementDto>[
              PlacementDto(
                toolId: 'setup.echo',
                pinId: 'pin-one',
                x: 0,
                y: 0,
                w: 1,
                h: 1,
              ),
              PlacementDto(
                toolId: 'setup.echo',
                pinId: 'pin-two',
                x: 1,
                y: 0,
                w: 1,
                h: 1,
              ),
            ],
          ),
        ),
        lastOutcomeLoadProvider.overrideWithValue((_) => const []),
        lastOutcomePersistProvider.overrideWithValue(
          ({
            required boardKey,
            required pinId,
            required toolId,
            required result,
            argsJson,
          }) {},
        ),
        toolsLoaderProvider.overrideWithValue(() => [_externalTool]),
        dispatchStreamFnProvider.overrideWithValue(
          stubDispatchStream(
            ({required toolId, required args, required approve}) async =>
                throw StateError('remote External used local dispatch'),
          ),
        ),
      ],
    );

/// The test-owned container outlives the widget tree, so the draft save timer
/// armed by typing has to be flushed before the test ends.
void _flushDrafts(ProviderContainer container) =>
    container.read(inlineDraftProvider).flushAll();

Future<void> _pumpModalForPin(
  WidgetTester tester,
  ProviderContainer container,
  PinKey pinKey,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: UpegTheme.darkTheme(),
        home: ExpandedModalPage(tool: _externalTool, pinKey: pinKey),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final class _ExternalModalPinRobot {
  const _ExternalModalPinRobot(this.tester);

  final WidgetTester tester;

  Future<void> enterAndRun(String value) async {
    await tester.enterText(find.byKey(const Key('field-message')), value);
    await tester.pump();
    await tester.tap(find.byKey(const Key('expanded-modal-run-btn')));
    await tester.pumpAndSettle();
  }

  void expectCachedFailure({
    required ProviderContainer container,
    required PinKey pin,
    required String message,
  }) {
    final cached = container.read(lastOutcomeProvider)[pin];
    expect(cached?.result.ok, isFalse);
    expect(cached?.result.error?.code, 'remote_tool_failed');
    expect(cached?.result.errorMessage, message);
    expect(cached?.args, ToolArgs.fromJsonObject({'message': 'failed input'}));
    expect(find.text(message), findsOneWidget);
    expect(find.text('ok'), findsNothing);
    expect(find.byKey(const Key('expanded-modal-outcome')), findsOneWidget);
  }

  void expectCachedResults({
    required ProviderContainer container,
    required PinKey firstPinKey,
    required PinKey secondPinKey,
  }) {
    final outcomes = container.read(lastOutcomeProvider);
    expect(outcomes.keys, containsAll(<PinKey>[firstPinKey, secondPinKey]));
    expect(outcomes, hasLength(2));
    expect(outcomes[firstPinKey]?.result.primaryOutputText, 'first result');
    expect(outcomes[secondPinKey]?.result.primaryOutputText, 'second result');
  }

  void expectModalResult(String value) =>
      expect(find.text(value), findsOneWidget);
}

void main() {
  testWidgets('host-only modal runs remotely only after the user retries', (
    tester,
  ) async {
    final client = _AttachRecorder([const AttachReadinessNotApplicable()]);
    final store = _MemoryStore()..config = HostAttachConfig.empty;
    final tool = fixtureToolDto(
      id: 'media.native',
      label: 'Native tool',
      invoker: InvokerDto.function,
      inputFields: const [
        InputFieldDto(
          key: 'message',
          label: 'Message',
          fieldType: InputFieldType.text(),
          required_: true,
        ),
      ],
    );
    await _pump(tester, client, tool: tool, store: store);
    final robot = _ExternalModalRobot(tester);
    await robot.enterMessage('preserved');
    expect(client.dispatchCalls, 0);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ExpandedModalPage)),
    );
    container
        .read(hostAttachConfigProvider.notifier)
        .save(const HostAttachConfig(baseUrl: 'http://host', token: 'token'));
    await tester.pumpAndSettle();
    expect(client.dispatchCalls, 0);
    await robot.run();
    expect(client.dispatchCalls, 1);
    expect(client.lastArgs, ToolArgs.fromJsonObject({'message': 'preserved'}));
  });

  testWidgets('supported browser tool does not offer host pairing', (
    tester,
  ) async {
    final client = _AttachRecorder([const AttachReadinessNotApplicable()]);
    final store = _MemoryStore()..config = HostAttachConfig.empty;
    final tool = fixtureToolDto(
      id: 'local.echo',
      label: 'Local',
      invoker: InvokerDto.function,
    );
    await _pump(tester, client, tool: tool, store: store, supported: true);
    expect(find.byKey(hostPairingButtonKey), findsNothing);
  });

  testWidgets('supported browser tool stays local when a host is paired', (
    tester,
  ) async {
    final client = _AttachRecorder([const AttachReadinessNotApplicable()]);
    var localCalls = 0;
    final tool = fixtureToolDto(
      id: 'local.echo',
      label: 'Local',
      invoker: InvokerDto.function,
      inputFields: const [
        InputFieldDto(
          key: 'message',
          label: 'Message',
          fieldType: InputFieldType.text(),
          required_: true,
        ),
      ],
    );
    await _pump(
      tester,
      client,
      tool: tool,
      supported: true,
      webDispatch:
          ({
            required toolId,
            required args,
            boardKey,
            pinId,
            required approve,
          }) async {
            localCalls++;
            return _result('local');
          },
    );
    final robot = _ExternalModalRobot(tester);
    await robot.enterMessage('input');
    await robot.run();
    expect(localCalls, 1);
    expect(client.dispatchCalls, 0);
  });

  testWidgets('remote authentication failure offers connection settings', (
    tester,
  ) async {
    final client = _AttachRecorder([
      const AttachReadinessNotApplicable(),
    ], dispatchResult: const AttachDispatchUnauthorized());
    await _pump(tester, client);
    final robot = _ExternalModalRobot(tester);
    await robot.enterMessage('input');
    await robot.run();
    expect(client.dispatchCalls, 1);
    expect(find.byKey(hostPairingButtonKey), findsOneWidget);
  });

  testWidgets(
    'should display and cache a pinned remote tool failure as an error',
    (tester) async {
      const message = 'Remote command refused the request';
      final client = _AttachRecorder(
        [const AttachReadinessNotApplicable()],
        dispatchResult: const AttachDispatchToolError(
          CanonicalToolError(code: 'remote_tool_failed', message: message),
        ),
      );
      final pin = (BoardKey.parse('dev'), PinId.parse('pin-one'));
      final container = _duplicatePinContainer(client);
      addTearDown(container.dispose);
      final robot = _ExternalModalPinRobot(tester);
      await _pumpModalForPin(tester, container, pin);

      await robot.enterAndRun('failed input');

      robot.expectCachedFailure(
        container: container,
        pin: pin,
        message: message,
      );
      expect(client.dispatchCalls, 1);
      _flushDrafts(container);
    },
  );
  testWidgets(
    'should block missing setup then preserve entered args and dispatch once after recheck',
    (tester) async {
      final client = _AttachRecorder([
        const AttachReadinessOk(_missing),
        const AttachReadinessOk(_ready),
      ]);
      await _pump(tester, client);
      final robot = _ExternalModalRobot(tester);

      await robot.enterMessage('kept across recheck');
      robot.expectSetupVisible();
      robot.expectRunEnabled(false);
      expect(client.dispatchCalls, 0);

      await robot.recheck();
      robot.expectSetupNotVisible();
      robot.expectRunEnabled(true);
      await robot.run();

      expect(client.dispatchCalls, 1);
      expect(client.lastArgs?.toJsonObject(), {
        'message': 'kept across recheck',
      });
    },
  );

  testWidgets('should allow unchecked credential PATH readiness to run', (
    tester,
  ) async {
    final client = _AttachRecorder([const AttachReadinessOk(_unchecked)]);
    await _pump(tester, client);
    final robot = _ExternalModalRobot(tester);

    await robot.enterMessage('runtime check');
    robot.expectRunEnabled(true);
    await robot.run();

    expect(client.dispatchCalls, 1);
  });

  testWidgets('should allow imported External with no requirements to run', (
    tester,
  ) async {
    final client = _AttachRecorder([const AttachReadinessNotApplicable()]);
    await _pump(tester, client);
    final robot = _ExternalModalRobot(tester);

    await robot.enterMessage('mcp proxy');
    robot.expectRunEnabled(true);
    await robot.run();

    expect(client.inspectionCalls, 1);
    expect(client.dispatchCalls, 1);
  });

  testWidgets(
    'should invalidate cached ready when dispatch reports missing readiness',
    (tester) async {
      final client = _AttachRecorder(
        [const AttachReadinessOk(_ready), const AttachReadinessOk(_missing)],
        dispatchResult: const AttachDispatchToolError(
          CanonicalToolError(
            code: 'tool_error',
            message: 'command disappeared',
            details:
                '{"readiness":{"status":"missing_executable","command":"upeg_setup_probe"}}',
          ),
        ),
      );
      await _pump(tester, client);
      final robot = _ExternalModalRobot(tester);

      await robot.enterMessage('do not retry automatically');
      robot.expectRunEnabled(true);
      await robot.run();
      robot.expectSetupVisible();

      expect(client.dispatchCalls, 1);
      expect(client.inspectionCalls, 2);
    },
  );

  testWidgets(
    'should cache each remote modal result under its own duplicate pin id',
    (tester) async {
      final client = _AttachRecorder(
        [const AttachReadinessNotApplicable()],
        dispatchResults: <AttachDispatchResult>[
          AttachDispatchOk(_result('first result')),
          AttachDispatchOk(_result('second result')),
        ],
      );
      final firstPinKey = (BoardKey.parse('dev'), PinId.parse('pin-one'));
      final secondPinKey = (BoardKey.parse('dev'), PinId.parse('pin-two'));
      final container = _duplicatePinContainer(client);
      addTearDown(container.dispose);
      final robot = _ExternalModalPinRobot(tester);

      await _pumpModalForPin(tester, container, firstPinKey);
      await robot.enterAndRun('first input');
      robot.expectModalResult('first result');
      await _pumpModalForPin(tester, container, secondPinKey);
      await robot.enterAndRun('second input');
      robot.expectModalResult('second result');

      robot.expectCachedResults(
        container: container,
        firstPinKey: firstPinKey,
        secondPinKey: secondPinKey,
      );
      _flushDrafts(container);
    },
  );
}
