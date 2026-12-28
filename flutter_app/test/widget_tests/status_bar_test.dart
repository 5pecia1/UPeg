/// Widget tests for [StatusBar].
///
/// Drives the bar against a synthetic Riverpod scope so the FRB calls
/// are never hit. We verify that the board title + pinned-count text
/// reflects the currently-selected board.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/pause.dart';
import 'package:upeg/src/rust/api/status.dart'
    show McpImportPhaseDto, NetworkReachabilityDto, NetworkStatusDto;
import 'package:upeg/src/rust/api/tweaks.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/status_provider.dart';
import 'package:upeg/src/state/project_context_provider.dart';
import 'package:upeg/src/state/tweaks_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/status_bar.dart';

import '../test_helpers/pegboard_selection_overrides.dart';

import '../test_helpers/i18n_test_catalog.dart';

const BoardDto _dev = BoardDto(key: 'dev', title: 'Dev');
const BoardDto _prod = BoardDto(key: 'prod', title: 'Prod');

const PlacementDto _placement = PlacementDto(
  toolId: 'num.hex_to_decimal',
  pinId: 'num.hex_to_decimal',
  x: 0,
  y: 0,
  w: 1,
  h: 1,
);

const StatusSnapshotDto _defaultStatus = StatusSnapshotDto(
  network: NetworkStatusDto(
    reachability: NetworkReachabilityDto.loopbackOnly,
    label: 'loopback-only',
  ),
  paused: PausedStateDto.running,
  mcpImportCount: 0,
  mcpImportPhase: McpImportPhaseDto.done,
  buildVersion: '0.0.0',
);

TweaksDto _tweaks(String locale) => TweaksDto(
  theme: 'Dark',
  accent: 'Green',
  showHoles: true,
  locale: locale,
  localHttpHost: false,
);

ProviderContainer _scope({
  required List<BoardDto> boards,
  required Map<String, List<PlacementDto>> layouts,
  String? selectedKey,
  StatusSnapshotDto status = _defaultStatus,
  ProjectDefinition? project,
  bool isWeb = false,
}) {
  final container = ProviderContainer(
    overrides: [
      ...i18nTestOverrides,
      tweaksLoaderProvider.overrideWith(
        (ref) =>
            () => _tweaks('En'),
      ),
      tweaksSaverProvider.overrideWith((ref) => (TweaksDto _) {}),
      ...pegboardSelectionOverrides(boardKey: selectedKey),
      boardsLoaderProvider.overrideWith(
        (ref) =>
            () => boards,
      ),
      layoutLoaderProvider.overrideWith(
        (ref) =>
            (query) => LayoutSnapshotDto(
              boardKey: query.boardKey.value,
              boardCols: 6,
              placements:
                  layouts[query.boardKey.value] ?? const <PlacementDto>[],
            ),
      ),
      statusSnapshotProvider.overrideWith(() => _FakeStatusNotifier(status)),
      isWasmRuntimeProvider.overrideWithValue(isWeb),
      projectContextApiProvider.overrideWithValue(_ProjectApi(project)),
    ],
  );
  if (selectedKey != null) {
    container
        .read(currentBoardKeyProvider.notifier)
        .select(BoardKey.parse(selectedKey));
  }
  return container;
}

class _FakeStatusNotifier extends StatusNotifier {
  _FakeStatusNotifier(this._initial);

  final StatusSnapshotDto _initial;

  @override
  StatusSnapshotDto build() => _initial;
}

class _ProjectApi implements ProjectContextApi {
  const _ProjectApi(this.project);
  final ProjectDefinition? project;

  @override
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) => throw UnimplementedError();

  @override
  Future<ProjectDefinition?> current() async => project;

  @override
  Future<ProjectDefinition> validateRoot(String root) =>
      Future<ProjectDefinition>.error(UnimplementedError());

  @override
  Future<ProjectActivation> activate(String root) =>
      Future<ProjectActivation>.error(UnimplementedError());

  @override
  Future<void> close() => Future<void>.error(UnimplementedError());

  @override
  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  }) => Future<ProjectActivation>.error(UnimplementedError());
}

Widget _harness(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: UpegTheme.darkTheme(),
      home: const Scaffold(body: StatusBar()),
    ),
  );
}

void main() {
  group('StatusBar', () {
    testWidgets('StatusBar_shows_the_selected_board_title_and_pinned_count', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev, _prod],
        layouts: const <String, List<PlacementDto>>{
          'dev': <PlacementDto>[_placement, _placement],
        },
        selectedKey: 'dev',
      );
      addTearDown(container.dispose);

      // Pre-resolve futures so the bar reads `.value`.
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(find.text('Dev'), findsOneWidget);
      expect(find.text(' · 2 pinned'), findsOneWidget);
    });

    testWidgets(
      'StatusBar_shows_the_title_placeholder_when_nothing_is_selected',
      (tester) async {
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{},
          selectedKey: null,
        );
        addTearDown(container.dispose);

        await container.read(boardsProvider.future);

        await tester.pumpWidget(_harness(container));
        await tester.pump(); // initial frame
        await tester.pump();

        // Em-dash sentinel from status_bar.dart's `boardTitle = '—'`.
        expect(find.text('—'), findsOneWidget);
        expect(find.text(' · 0 pinned'), findsOneWidget);
      },
    );

    testWidgets('native status names the MCP/HTTP surface, not internet', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.remoteBindAllowed,
            label: 'remote-bind allowed',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: 0,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.0.0',
        ),
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      const _StatusNetworkRobot().expectStatus(
        label: i18nEn('desktop.status.network_non_loopback'),
        tooltip: i18nEn('desktop.status.network_non_loopback_help'),
      );
      const _StatusNetworkRobot().expectRawLabelHidden('remote-bind allowed');
    });

    testWidgets('native status explains local and inactive MCP/HTTP', (
      tester,
    ) async {
      for (final reachability in <NetworkReachabilityDto>[
        NetworkReachabilityDto.loopbackOnly,
        NetworkReachabilityDto.offline,
      ]) {
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{},
          selectedKey: 'dev',
          status: StatusSnapshotDto(
            network: NetworkStatusDto(
              reachability: reachability,
              label: 'offline',
            ),
            paused: PausedStateDto.running,
            mcpImportCount: 0,
            mcpImportPhase: McpImportPhaseDto.done,
            buildVersion: '0.0.0',
          ),
        );
        await container.read(boardsProvider.future);
        await container.read(
          layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
        );
        await tester.pumpWidget(_harness(container));
        await tester.pumpAndSettle();
        final key = reachability == NetworkReachabilityDto.loopbackOnly
            ? 'loopback'
            : 'off';
        const _StatusNetworkRobot().expectStatus(
          label: i18nEn('desktop.status.network_$key'),
          tooltip: i18nEn('desktop.status.network_${key}_help'),
        );
        const _StatusNetworkRobot().expectRawLabelHidden('offline');
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }
    });

    testWidgets('web status omits native host and project indicators', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        isWeb: true,
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      const _StatusNetworkRobot().expectWebIndicatorsHidden();
    });

    testWidgets(
      'StatusBar_shows_a_compact_project_name_with_full_root_tooltip',
      (tester) async {
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{},
          project: const ProjectDefinition(
            root: '/very/long/path/to/a/project',
            name: 'Project A',
            boardCount: 0,
            toolkits: [],
          ),
        );
        addTearDown(container.dispose);
        await container.read(boardsProvider.future);
        await tester.pumpWidget(_harness(container));
        await tester.pumpAndSettle();

        expect(find.text('project Project A'), findsOneWidget);
        expect(find.byTooltip('/very/long/path/to/a/project'), findsOneWidget);
      },
    );

    testWidgets(
      'always_on_status_text_uses_fg3_the_at_least_3_to_1_contrast_token',
      (tester) async {
        // Regression guard: always-on status info like paused used to be
        // drawn in fg4 (~2.4:1) — pin it to fg3, which satisfies the
        // minNonTextContrast floor.
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{},
          selectedKey: 'dev',
          status: const StatusSnapshotDto(
            network: NetworkStatusDto(
              reachability: NetworkReachabilityDto.loopbackOnly,
              label: 'loopback-only',
            ),
            paused: PausedStateDto.paused,
            mcpImportCount: 3,
            mcpImportPhase: McpImportPhaseDto.done,
            buildVersion: '0.0.0',
          ),
        );
        addTearDown(container.dispose);
        await container.read(boardsProvider.future);
        await container.read(
          layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
        );

        await tester.pumpWidget(_harness(container));
        await tester.pumpAndSettle();

        final tokens = UpegTheme.darkTheme().extension<UpegTokens>()!;
        for (final label in [
          'paused',
          'imports 3',
          i18nEn('desktop.status.network_loopback'),
          'v0.0.0',
        ]) {
          final text = tester.widget<Text>(find.text(label));
          expect(
            text.style?.color,
            tokens.fg3,
            reason: '"$label" status text must be fg3',
          );
          expect(text.style?.color, isNot(tokens.fg4));
        }
      },
    );

    testWidgets('StatusBar_shows_the_paused_badge_when_paused', (tester) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.paused,
          mcpImportCount: 0,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.0.0',
        ),
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(find.text('paused'), findsOneWidget);
    });

    testWidgets('StatusBar_hides_the_paused_badge_when_running', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: 0,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.0.0',
        ),
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(find.text('paused'), findsNothing);
    });

    testWidgets(
      'StatusBar_renders_the_MCP_import_count_from_the_provider_value',
      (tester) async {
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{},
          selectedKey: 'dev',
          status: const StatusSnapshotDto(
            network: NetworkStatusDto(
              reachability: NetworkReachabilityDto.loopbackOnly,
              label: 'loopback-only',
            ),
            paused: PausedStateDto.running,
            mcpImportCount: 3,
            mcpImportPhase: McpImportPhaseDto.done,
            buildVersion: '0.0.0',
          ),
        );
        addTearDown(container.dispose);
        await container.read(boardsProvider.future);
        await container.read(
          layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
        );

        await tester.pumpWidget(_harness(container));
        await tester.pumpAndSettle();

        expect(find.text('imports 3'), findsOneWidget);
      },
    );

    testWidgets('StatusBar_hides_the_badge_when_the_MCP_import_count_is_zero', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: 0,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.0.0',
        ),
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(find.textContaining('imports '), findsNothing);
    });

    testWidgets('StatusBar_shows_a_loading_chip_while_imports_are_loading', (
      tester,
    ) async {
      // The embedded host starts serving before it loads imports. During
      // that window a count of 0 means "not in yet", not "no imports",
      // so the chip must say so (`upeg_cli::infrastructure::mcp_imports` module docs).
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: 0,
          mcpImportPhase: McpImportPhaseDto.loading,
          buildVersion: '0.0.0',
        ),
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(
        find.text(i18nEn('desktop.status.imports_loading')),
        findsOneWidget,
      );
    });

    testWidgets(
      'StatusBar_shows_the_loading_chip_instead_of_a_count_while_loading',
      (tester) async {
        // A count shown mid-load is an intermediate value — it must not
        // pose as the final count.
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{},
          selectedKey: 'dev',
          status: const StatusSnapshotDto(
            network: NetworkStatusDto(
              reachability: NetworkReachabilityDto.loopbackOnly,
              label: 'loopback-only',
            ),
            paused: PausedStateDto.running,
            mcpImportCount: 3,
            mcpImportPhase: McpImportPhaseDto.loading,
            buildVersion: '0.0.0',
          ),
        );
        addTearDown(container.dispose);
        await container.read(boardsProvider.future);
        await container.read(
          layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
        );

        await tester.pumpWidget(_harness(container));
        await tester.pumpAndSettle();

        expect(
          find.text(i18nEn('desktop.status.imports_loading')),
          findsOneWidget,
        );
        expect(find.text('imports 3'), findsNothing);
      },
    );

    testWidgets('StatusBar_clears_the_loading_chip_once_loading_finishes', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: 3,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.0.0',
        ),
      );
      addTearDown(container.dispose);
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(find.text(i18nEn('desktop.status.imports_loading')), findsNothing);
      expect(find.text('imports 3'), findsOneWidget);
    });

    testWidgets('StatusBar_recalls_statusSnapshot_every_2_seconds', (
      tester,
    ) async {
      // Counter-backed reader: every Notifier tick bumps the counter
      // and renders `imports $calls` so the assertion is a pure DOM read.
      var calls = 0;
      StatusSnapshotDto reader() {
        calls++;
        return StatusSnapshotDto(
          network: const NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: calls,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.0.0',
        );
      }

      final container = ProviderContainer(
        overrides: [
          ...i18nTestOverrides,
          ...pegboardSelectionOverrides(boardKey: 'dev'),
          boardsLoaderProvider.overrideWith(
            (ref) =>
                () => const <BoardDto>[_dev],
          ),
          layoutLoaderProvider.overrideWith(
            (ref) =>
                (query) => LayoutSnapshotDto(
                  boardKey: query.boardKey.value,
                  boardCols: 6,
                  placements: const <PlacementDto>[],
                ),
          ),
          statusReaderProvider.overrideWithValue(reader),
        ],
      );
      // We dispose the container explicitly at the end of the test
      // so the timer cancellation runs INSIDE the test body, before
      // the binding's `!timersPending` invariant fires.
      container
          .read(currentBoardKeyProvider.notifier)
          .select(BoardKey.parse('dev'));
      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pump(); // initial frame
      expect(calls, 1);
      expect(find.text('imports 1'), findsOneWidget);

      // Advance fake time past one refresh interval.
      await tester.pump(kStatusRefreshInterval);
      expect(calls, 2);
      expect(find.text('imports 2'), findsOneWidget);

      // Dispose the container so the Notifier's `onDispose` fires
      // and cancels the timer — Flutter's testing harness fails the
      // test otherwise on the `!timersPending` invariant. We replace
      // `addTearDown` here so the dispose runs INSIDE the test body
      // (before the binding's invariant check), not after it.
      container.dispose();
      await tester.pump();
    });

    testWidgets('StatusBar_renders_buildVersion_from_the_provider_value', (
      tester,
    ) async {
      final container = _scope(
        boards: const <BoardDto>[_dev],
        layouts: const <String, List<PlacementDto>>{},
        selectedKey: 'dev',
        status: const StatusSnapshotDto(
          network: NetworkStatusDto(
            reachability: NetworkReachabilityDto.loopbackOnly,
            label: 'loopback-only',
          ),
          paused: PausedStateDto.running,
          mcpImportCount: 0,
          mcpImportPhase: McpImportPhaseDto.done,
          buildVersion: '0.42.1',
        ),
      );
      addTearDown(container.dispose);

      await container.read(boardsProvider.future);
      await container.read(
        layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
      );

      await tester.pumpWidget(_harness(container));
      await tester.pumpAndSettle();

      expect(find.text('v0.42.1'), findsOneWidget);
    });

    testWidgets(
      'switching_the_locale_to_Korean_renders_status_bar_copy_in_Korean_live',
      (tester) async {
        final container = _scope(
          boards: const <BoardDto>[_dev],
          layouts: const <String, List<PlacementDto>>{
            'dev': <PlacementDto>[_placement, _placement],
          },
          selectedKey: 'dev',
        );
        addTearDown(container.dispose);
        await container.read(boardsProvider.future);
        await container.read(
          layoutProvider(LayoutQuery.all(BoardKey.parse('dev'))).future,
        );
        await container.read(tweaksProvider.future);

        await tester.pumpWidget(_harness(container));
        await tester.pumpAndSettle();

        // English first — the catalog row, not a re-typed literal.
        expect(
          find.text(i18nEn('desktop.status.board_prefix')),
          findsOneWidget,
        );
        expect(
          find.text(i18nEn('desktop.status.pinned_count', {'count': '2'})),
          findsOneWidget,
        );

        // Live flip: saving Ko tweaks re-renders without a remount (K05).
        await container.read(tweaksProvider.notifier).save(_tweaks('Ko'));
        await tester.pumpAndSettle();

        expect(find.text(i18nEn('desktop.status.board_prefix')), findsNothing);
        expect(
          find.text(i18nKo('desktop.status.board_prefix')),
          findsOneWidget,
        );
        expect(
          find.text(i18nKo('desktop.status.pinned_count', {'count': '2'})),
          findsOneWidget,
        );
        expect(
          find.text(i18nKo('desktop.status.network_loopback')),
          findsOneWidget,
        );
      },
    );
  });
}

class _StatusNetworkRobot {
  const _StatusNetworkRobot();

  void expectStatus({required String label, required String tooltip}) {
    expect(find.text(label), findsOneWidget);
    expect(find.byKey(const Key('status-network')), findsOneWidget);
    final widget = find
        .byKey(const Key('status-network'))
        .evaluate()
        .single
        .widget;
    expect((widget as Tooltip).message, tooltip);
  }

  void expectWebIndicatorsHidden() {
    expect(find.byKey(const Key('status-network')), findsNothing);
    expect(find.byKey(const Key('status-project-context')), findsNothing);
    expect(find.text('offline'), findsNothing);
  }

  void expectRawLabelHidden(String label) {
    expect(find.text(label), findsNothing);
  }
}
