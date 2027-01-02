import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/rust/api/embed.dart';
import 'package:upeg/src/widgets/embed_iframe_factory.dart';
import 'package:upeg/src/widgets/expanded_modal/webview_panel.dart';
import 'package:webview_all/webview_all.dart';

import '../test_helpers/i18n_test_catalog.dart';

class _NoopIframeFactory extends IframeFactory {
  const _NoopIframeFactory();

  @override
  String register(String url, {void Function()? onLoad}) {
    // Don't fire onLoad — leaves the IframeLoadObserver in loading state
    // so the timeout overlay assertions can be deterministic.
    return 'noop-view-$url';
  }
}

class _RecordingIframeFactory extends IframeFactory {
  int ordinary = 0;
  int credentialless = 0;
  void Function()? onLoad;
  final toggleable = <_RecordedMount>[];

  @override
  String register(String url, {void Function()? onLoad}) {
    ordinary++;
    this.onLoad = onLoad;
    return 'ordinary';
  }

  @override
  String registerCredentialless(String url, {void Function()? onLoad}) {
    credentialless++;
    this.onLoad = onLoad;
    return 'credentialless';
  }

  @override
  IframeMount mountToggleableCredentialless(
    String url, {
    required VoidCallback onLoad,
  }) {
    final mount = _RecordedMount(url, onLoad);
    toggleable.add(mount);
    return mount.handle;
  }
}

class _RecordedMount {
  _RecordedMount(this.url, this.onLoad);

  final String url;
  final VoidCallback onLoad;
  final visibilities = <bool>[];
  var disposals = 0;

  IframeMount get handle => (
    view: KeyedSubtree(
      key: UniqueKey(),
      child: const SizedBox.expand(key: Key('embed-view-credentialless')),
    ),
    setVisible: visibilities.add,
    dispose: () => disposals++,
  );
}

class _EmbedRobot {
  _EmbedRobot(this.tester);
  final WidgetTester tester;

  Future<void> pump({
    required bool optIn,
    bool defer = false,
    bool boardTile = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...i18nTestOverrides],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: boardTile ? 416 : (defer ? 300 : 500),
                height: boardTile ? 136 : (defer ? 82 : 300),
                child: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://transform.tools/json-to-typescript',
                  ),
                  transformToolsEmbed: optIn,
                  deferWebLoad: defer,
                  boardTile: boardTile,
                  debugTargetOverride: const WebViewTarget.web(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  void expectLink(bool visible) => expect(
    find.byKey(const Key('webview-panel-open-externally')),
    visible ? findsOneWidget : findsNothing,
  );

  Future<void> activateLink() async {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
  }

  Future<void> toggleEmbed() async {
    await tester.tap(find.byKey(const Key('webview-panel-toggle-inline')));
    await tester.pump();
  }

  void expectBoardPreview() {
    expect(
      find.text('Convert JSON to TypeScript types.').hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Open on board').hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('webview-panel-open-externally')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Transform.tools'), findsNothing);
  }
}

void main() {
  group('WebViewPanel', () {
    final originalDesktopBuilder = desktopWebViewBuilder;
    final originalLauncher = webViewPanelLauncher;
    final originalResolver = webViewTargetResolver;
    final originalCredentiallessSupported = credentiallessSupported;

    setUp(() {
      embedIframeFactory = const _NoopIframeFactory();
      desktopWebViewBuilder = (url, userAgent, onControllerReady) =>
          SizedBox.expand(
            key: const Key('webview-panel-inappwebview'),
            child: Text('webview|url:$url|ua:${userAgent ?? "default"}'),
          );
    });

    tearDown(() {
      embedIframeFactory = const DartUiWebIframeFactory();
      desktopWebViewBuilder = originalDesktopBuilder;
      webViewPanelLauncher = originalLauncher;
      webViewTargetResolver = originalResolver;
      credentiallessSupported = originalCredentiallessSupported;
    });

    testWidgets(
      'should retain a keyboard-accessible link after the supported frame loads',
      (tester) async {
        final factory = _RecordingIframeFactory();
        embedIframeFactory = factory;
        credentiallessSupported = () => true;
        Uri? opened;
        webViewPanelLauncher = (uri) async {
          opened = uri;
          return true;
        };
        final robot = _EmbedRobot(tester);
        await robot.pump(optIn: true);
        expect(factory.credentialless, 1);
        robot.expectLink(true);
        factory.onLoad!();
        await tester.pump();
        robot.expectLink(true);
        await robot.activateLink();
        expect(opened.toString(), 'https://transform.tools/json-to-typescript');
      },
    );

    testWidgets(
      'should offer an immediate link when credentialless is unsupported',
      (tester) async {
        final factory = _RecordingIframeFactory();
        embedIframeFactory = factory;
        credentiallessSupported = () => false;
        final robot = _EmbedRobot(tester);
        await robot.pump(optIn: true);
        expect(factory.credentialless, 0);
        expect(factory.ordinary, 0);
        robot.expectLink(true);
      },
    );

    testWidgets('should leave other embeds on the ordinary iframe path', (
      tester,
    ) async {
      final factory = _RecordingIframeFactory();
      embedIframeFactory = factory;
      credentiallessSupported = () => false;
      final robot = _EmbedRobot(tester);
      await robot.pump(optIn: false, defer: true);
      expect(factory.ordinary, 1);
      expect(factory.credentialless, 0);
      robot.expectLink(false);
    });

    testWidgets(
      'Dev board embed opens in the browser without starting an iframe',
      (tester) async {
        final factory = _RecordingIframeFactory();
        embedIframeFactory = factory;
        credentiallessSupported = () => true;
        Uri? opened;
        webViewPanelLauncher = (uri) async {
          opened = uri;
          return true;
        };
        final robot = _EmbedRobot(tester);
        await robot.pump(optIn: true, defer: true);
        await tester.pump(kIframeLoadTimeout);
        expect(find.text('Convert JSON to TypeScript types.'), findsOneWidget);
        expect(find.text('Open on board'), findsOneWidget);
        expect(find.text('Could not load the embed.'), findsNothing);

        await robot.activateLink();
        expect(opened.toString(), 'https://transform.tools/json-to-typescript');
        expect(factory.ordinary, 0);
        expect(factory.credentialless, 0);
        expect(factory.toggleable, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('should open the compact board embed from its primary action', (
      tester,
    ) async {
      final factory = _RecordingIframeFactory();
      embedIframeFactory = factory;
      credentiallessSupported = () => true;
      final robot = _EmbedRobot(tester);
      await robot.pump(optIn: true, defer: true, boardTile: true);
      robot.expectBoardPreview();
      expect(factory.credentialless, 0);
      await robot.toggleEmbed();
      expect(factory.toggleable, hasLength(1));
      expect(
        find.byKey(const Key('embed-view-credentialless')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await robot.toggleEmbed();
      robot.expectBoardPreview();
    });

    testWidgets(
      'keyboard can open and close one credentialless Dev board embed',
      (tester) async {
        const iframe = Key('embed-view-credentialless');
        final factory = _RecordingIframeFactory();
        embedIframeFactory = factory;
        credentiallessSupported = () => true;
        final robot = _EmbedRobot(tester);
        await robot.pump(optIn: true, defer: true);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        final mount = factory.toggleable.single;
        expect(mount.url, 'https://transform.tools/json-to-typescript');
        expect(find.byKey(iframe), findsOneWidget);
        expect(find.text('Opening Transform.tools…'), findsOneWidget);
        mount.onLoad();
        await tester.pump();
        expect(find.text('Close embed'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(find.byKey(iframe), findsNothing);
        expect(find.text('Open on board'), findsOneWidget);
        expect(mount.disposals, 1);
        expect(factory.ordinary, 0);
        expect(factory.credentialless, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a timed-out Dev board embed is removed and can be retried', (
      tester,
    ) async {
      const iframe = Key('embed-view-credentialless');
      final factory = _RecordingIframeFactory();
      embedIframeFactory = factory;
      credentiallessSupported = () => true;
      final robot = _EmbedRobot(tester);
      await robot.pump(optIn: true, defer: true);
      await robot.toggleEmbed();
      final firstMount = factory.toggleable.single;
      expect(find.byKey(iframe), findsOneWidget);

      await tester.pump(kIframeLoadTimeout);
      await tester.pump();
      expect(find.byKey(iframe), findsNothing);
      expect(find.text('Could not load the embed.'), findsOneWidget);
      robot.expectLink(true);
      expect(firstMount.disposals, 1);
      await robot.toggleEmbed();
      firstMount.onLoad();
      await tester.pump();
      final retryMount = factory.toggleable.last;
      expect(factory.toggleable, hasLength(2));
      expect(factory.credentialless, 0);
      expect(find.text('Opening Transform.tools…'), findsOneWidget);
      retryMount.onLoad();
      await tester.pump();
      expect(find.text('Opening Transform.tools…'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(firstMount.disposals, 1);
      expect(retryMount.disposals, 1);
    });

    testWidgets(
      'covering the Dev board hides the same mount until it is revealed',
      (tester) async {
        final factory = _RecordingIframeFactory();
        embedIframeFactory = factory;
        credentiallessSupported = () => true;
        final robot = _EmbedRobot(tester);
        await robot.pump(optIn: true, defer: true);
        await robot.toggleEmbed();
        final mount = factory.toggleable.single;
        mount.onLoad();
        final panelContext = tester.element(find.byType(WebViewPanel));
        final navigator = Navigator.of(panelContext);
        unawaited(
          navigator.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Overlay')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(mount.visibilities.last, isFalse);
        expect(mount.disposals, 0);

        navigator.pop();
        await tester.pumpAndSettle();
        expect(mount.visibilities.last, isTrue);
        expect(mount.disposals, 0);
        expect(factory.toggleable, hasLength(1));
        expect(factory.credentialless, 0);
        expect(
          find.byKey(const Key('embed-view-credentialless')),
          findsOneWidget,
        );
      },
    );

    testWidgets('unsupported Dev board embed offers only the browser action', (
      tester,
    ) async {
      final factory = _RecordingIframeFactory();
      embedIframeFactory = factory;
      credentiallessSupported = () => false;
      final robot = _EmbedRobot(tester);
      await robot.pump(optIn: true, defer: true);
      expect(
        find.text('This browser cannot display the embed.'),
        findsOneWidget,
      );
      expect(find.text('Open on board'), findsNothing);
      robot.expectLink(true);
      expect(factory.ordinary, 0);
      expect(factory.credentialless, 0);
      expect(factory.toggleable, isEmpty);
    });

    testWidgets('a_web_target_renders_the_iframe_container', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/iframe',
                ),
                debugTargetOverride: const WebViewTarget.web(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('webview-panel-iframe')), findsOneWidget);
      expect(find.byKey(const Key('webview-panel-inappwebview')), findsNothing);
    });

    testWidgets('an_inAppWebView_target_renders_the_inappwebview_container', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/desktop',
                ),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const Key('webview-panel-inappwebview')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webview-panel-iframe')), findsNothing);
    });

    testWidgets('a_given_userAgent_is_forwarded_verbatim', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/pin',
                ),
                userAgent: kMobileUserAgent,
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      // The recording builder rendered `ua:<userAgent>` so we can assert
      // the panel forwarded the UA string through the seam.
      expect(find.textContaining('ua:$kMobileUserAgent'), findsOneWidget);
    });

    testWidgets('an_omitted_userAgent_is_forwarded_as_null', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/fullscreen',
                ),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      // Omitted `userAgent` => webview keeps the platform's
      // native UA (recorded as `ua:default` by the test builder).
      expect(find.textContaining('ua:default'), findsOneWidget);
    });

    testWidgets(
      'a_custom_User_Agent_string_is_forwarded_to_the_builder_verbatim',
      (tester) async {
        const customUa = 'TestBot/42.0 (Linux x86_64) CustomEngine/9.9';
        await tester.pumpWidget(
          ProviderScope(
            overrides: [...i18nTestOverrides],
            child: MaterialApp(
              home: Scaffold(
                body: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://example.test/custom-ua',
                  ),
                  userAgent: customUa,
                  debugTargetOverride: const WebViewTarget.inAppWebView(),
                ),
              ),
            ),
          ),
        );
        expect(find.textContaining('ua:$customUa'), findsOneWidget);
      },
    );

    testWidgets('a_given_viewportSize_wraps_the_renderer_in_a_SizedBox', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/mobile',
                ),
                viewportSize: const Size(390, 844),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );

      // The SizedBox wrapping the webview has exact dimensions
      final sizedBox = tester.widget<SizedBox>(find.byType(SizedBox).first);
      expect(sizedBox.width, 390);
      expect(sizedBox.height, 844);
    });

    testWidgets(
      'an_omitted_viewportSize_leaves_the_renderer_without_a_SizedBox_wrap',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [...i18nTestOverrides],
            child: MaterialApp(
              home: Scaffold(
                body: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://example.test/desktop',
                  ),
                  debugTargetOverride: const WebViewTarget.inAppWebView(),
                ),
              ),
            ),
          ),
        );

        // Only the SizedBox.expand from the test builder exists
        final sizedBoxes = tester.widgetList<SizedBox>(find.byType(SizedBox));
        final hasExactSize = sizedBoxes.any(
          (sb) => sb.width == 390 && sb.height == 844,
        );
        expect(hasExactSize, isFalse);
      },
    );

    test('kMobileUserAgent_contains_the_iphone_safari_signatures', () {
      // Server-side mobile-detection sniffers mostly work by matching
      // the `iPhone` / `Mobile` / `Safari` keywords. Pinning that the
      // constant carries all three core tokens catches an accidental
      // regression to a desktop UA.
      expect(kMobileUserAgent, contains('iPhone'));
      expect(kMobileUserAgent, contains('Mobile'));
      expect(kMobileUserAgent, contains('Safari'));
    });

    testWidgets('a_URL_change_forwards_the_new_URL_to_inAppWebView', (
      tester,
    ) async {
      // WebViewPanel rebuilds _InAppWebView when the resolution URL changes.
      // The desktop builder records url/userAgent so we can assert the
      // rebuild forwarded the new values.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/first',
                ),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      expect(
        find.textContaining('url:https://example.test/first'),
        findsOneWidget,
      );

      // Parent rebuild with different resolution URL
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/second',
                ),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      expect(
        find.textContaining('url:https://example.test/second'),
        findsOneWidget,
      );
    });

    testWidgets('on_Linux_the_open_external_browser_button_is_rendered', (
      tester,
    ) async {
      webViewTargetResolver = () => const WebViewTarget.linux();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/needs-external',
                ),
              ),
            ),
          ),
        ),
      );

      // Linux target shows the open-externally button, not webview or iframe
      expect(
        find.byKey(const Key('webview-panel-open-externally')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('webview-panel-inappwebview')), findsNothing);
      expect(find.byKey(const Key('webview-panel-iframe')), findsNothing);
    });

    testWidgets('a_URL_change_remounts_the_iframe', (tester) async {
      // Build iframe with first URL
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/first',
                ),
                debugTargetOverride: const WebViewTarget.web(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Iframe container rendered
      expect(find.byKey(const Key('webview-panel-iframe')), findsOneWidget);

      // Change URL — triggers didUpdateWidget which re-registers iframe
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/second',
                ),
                debugTargetOverride: const WebViewTarget.web(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Iframe container still renders (not destroyed)
      expect(find.byKey(const Key('webview-panel-iframe')), findsOneWidget);
    });

    testWidgets(
      'a_parent_rebuild_with_the_same_URL_does_not_reload_the_iframe',
      (tester) async {
        // Build iframe with URL
        await tester.pumpWidget(
          ProviderScope(
            overrides: [...i18nTestOverrides],
            child: MaterialApp(
              home: Scaffold(
                body: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://example.test/same',
                  ),
                  debugTargetOverride: const WebViewTarget.web(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('webview-panel-iframe')), findsOneWidget);

        // Parent rebuilds with SAME resolution URL
        await tester.pumpWidget(
          ProviderScope(
            overrides: [...i18nTestOverrides],
            child: MaterialApp(
              home: Scaffold(
                body: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://example.test/same',
                  ),
                  debugTargetOverride: const WebViewTarget.web(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Iframe container still there — no remount/reload
        expect(find.byKey(const Key('webview-panel-iframe')), findsOneWidget);
      },
    );

    testWidgets(
      'a_URL_change_recalls_the_inAppWebView_builder_with_the_new_URL',
      (tester) async {
        int buildCount = 0;
        Widget recordingBuilder(
          String url,
          String? userAgent,
          void Function(WebViewController)? onControllerReady,
        ) {
          buildCount++;
          return SizedBox.expand(
            key: const Key('webview-panel-inappwebview'),
            child: Text('webview|url:$url|ua:${userAgent ?? "default"}'),
          );
        }

        desktopWebViewBuilder = recordingBuilder;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [...i18nTestOverrides],
            child: MaterialApp(
              home: Scaffold(
                body: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://example.test/first',
                  ),
                  debugTargetOverride: const WebViewTarget.inAppWebView(),
                ),
              ),
            ),
          ),
        );
        expect(buildCount, 1);
        expect(
          find.textContaining('url:https://example.test/first'),
          findsOneWidget,
        );

        // Parent rebuild with different URL
        await tester.pumpWidget(
          ProviderScope(
            overrides: [...i18nTestOverrides],
            child: MaterialApp(
              home: Scaffold(
                body: WebViewPanel(
                  resolution: const EmbedResolutionDto(
                    url: 'https://example.test/second',
                  ),
                  debugTargetOverride: const WebViewTarget.inAppWebView(),
                ),
              ),
            ),
          ),
        );
        // didUpdateWidget URL change fires, then build fires
        expect(buildCount, greaterThanOrEqualTo(2));
        expect(
          find.textContaining('url:https://example.test/second'),
          findsOneWidget,
        );
      },
    );

    testWidgets('a_parent_rebuild_with_the_same_URL_does_not_reload_inAppWebView', (
      tester,
    ) async {
      int buildCount = 0;
      Widget recordingBuilder(
        String url,
        String? userAgent,
        void Function(WebViewController)? onControllerReady,
      ) {
        buildCount++;
        return SizedBox.expand(
          key: const Key('webview-panel-inappwebview'),
          child: Text('webview|url:$url|ua:${userAgent ?? "default"}'),
        );
      }

      desktopWebViewBuilder = recordingBuilder;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/same',
                ),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      expect(buildCount, 1);

      // Same widget rebuilds — should only call build, not initState/didUpdateWidget
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...i18nTestOverrides],
          child: MaterialApp(
            home: Scaffold(
              body: WebViewPanel(
                resolution: const EmbedResolutionDto(
                  url: 'https://example.test/same',
                ),
                debugTargetOverride: const WebViewTarget.inAppWebView(),
              ),
            ),
          ),
        ),
      );
      // build called again, but didUpdateWidget should NOT fire controller update
      expect(buildCount, greaterThanOrEqualTo(2));
    });
  });
}
