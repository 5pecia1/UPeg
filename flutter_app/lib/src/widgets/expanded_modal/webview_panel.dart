/// Platform-branching webview panel.
///
/// Sealed `WebViewTarget` selects exactly one renderer per platform from
/// a single switch:
///   * `web`          → `_IframeWithTimeout` (`<iframe>` + 5s fallback)
///   * `inAppWebView` → `_InAppWebView` (webview_all on supported native
///                      desktop/mobile targets)
///   * `linux`        → `_LinuxFallback` (copy/open externally, no
///                      embedded webview plugin dependency)
///
/// Mobile user-agent is OPT-IN per call site, not a hardcoded global.
/// Narrow pin-tile mounts pass `userAgent: kMobileUserAgent` so embed
/// sites render as mobile (single column, large hit targets). The
/// full-screen `EmbedPage` keeps the default desktop UA so wide layouts
/// use their full grid.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/embed.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/_iframe_platform_view_stub.dart'
    if (dart.library.html) 'package:upeg/src/widgets/_iframe_platform_view_web.dart';
import 'package:upeg/src/widgets/embed_iframe_factory.dart';
import 'package:upeg/src/widgets/iframe_load_observer.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

/// Single source for the iframe load timeout. Five seconds is generous
/// enough that a healthy page never trips it, short enough that the
/// fallback banner appears quickly when CSP/X-Frame-Options blocks render.
const Duration kIframeLoadTimeout = Duration(seconds: 5);

/// iOS Safari signature used when a caller opts into mobile rendering.
/// `iPhone` + `Mobile` + `Safari` tokens cover the widest range of
/// server-side mobile-detection sniffers including legacy ones that
/// only check the substring `iPhone`.
const String kMobileUserAgent =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
    'Mobile/15E148 Safari/604.1';

/// Test seam for the system-browser launcher (web fallback button).
@visibleForTesting
typedef WebViewUrlLauncher = Future<bool> Function(Uri uri);

@visibleForTesting
WebViewUrlLauncher webViewPanelLauncher = (uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Test seam for the desktop / mobile in-app webview. Production wires
/// the real `webview_all` widget; widget tests overwrite this with a
/// sizedplaceholder because `WebViewWidget` needs a real platform
/// channel. Receives the URL + resolved UA + an optional controller
/// callback so callers (e.g. Controlled Embed) can capture the live
/// `WebViewController` for selector-adapter driving. Mirrors the
/// [`embedIframeFactory`] pattern.
@visibleForTesting
typedef DesktopWebViewBuilder =
    Widget Function(
      String url,
      String? userAgent,
      void Function(WebViewController)? onControllerReady,
    );

@visibleForTesting
DesktopWebViewBuilder desktopWebViewBuilder = _defaultDesktopWebViewBuilder;

Widget _defaultDesktopWebViewBuilder(
  String url,
  String? userAgent,
  void Function(WebViewController)? onControllerReady,
) {
  final controller = WebViewController();
  unawaited(
    _configureAndLoadController(
      controller: controller,
      url: url,
      userAgent: userAgent,
      onPageFinished: () => onControllerReady?.call(controller),
    ),
  );
  return WebViewWidget(
    key: const Key('webview-panel-inappwebview'),
    controller: controller,
  );
}

Future<void> _configureAndLoadController({
  required WebViewController controller,
  required String url,
  required String? userAgent,
  required void Function()? onPageFinished,
  bool Function()? isCurrent,
}) async {
  bool current() => isCurrent?.call() ?? true;

  await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
  if (!current()) return;

  if (onPageFinished != null) {
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (_) {
          if (current()) onPageFinished();
        },
      ),
    );
    if (!current()) return;
  }

  if (userAgent != null) {
    await controller.setUserAgent(userAgent);
    if (!current()) return;
  }

  await controller.loadRequest(Uri.parse(url));
}

/// Sealed enum: which renderer should `WebViewPanel` mount.
///
/// Drives the [`WebViewPanel`] switch. Computed by [`webViewTargetResolver`]
/// from `kIsWeb`; widget tests overwrite the result via
/// [`WebViewPanel.debugTargetOverride`].
sealed class WebViewTarget {
  const WebViewTarget();
  const factory WebViewTarget.web() = _WebViewTargetWeb;
  const factory WebViewTarget.inAppWebView() = _WebViewTargetInApp;
  const factory WebViewTarget.linux() = _WebViewTargetLinux;
}

final class _WebViewTargetWeb extends WebViewTarget {
  const _WebViewTargetWeb();
}

final class _WebViewTargetInApp extends WebViewTarget {
  const _WebViewTargetInApp();
}

final class _WebViewTargetLinux extends WebViewTarget {
  const _WebViewTargetLinux();
}

WebViewTarget _defaultWebViewTargetFor() {
  if (kIsWeb) return const WebViewTarget.web();
  if (defaultTargetPlatform == TargetPlatform.linux) {
    return const WebViewTarget.linux();
  }
  return const WebViewTarget.inAppWebView();
}

/// Test seam for the platform branch. Production reads
/// [`_defaultWebViewTargetFor`]; widget tests overwrite this with a
/// fixed-result closure (mirrors the [`desktopWebViewBuilder`] /
/// [`embedIframeFactory`] / [`webViewPanelLauncher`] seams).
@visibleForTesting
WebViewTarget Function() webViewTargetResolver = _defaultWebViewTargetFor;

/// Whether the resolved platform target can supply a live
/// [`WebViewController`] for inline JavaScript driving.
///
/// Only the in-app webview target (native desktop/mobile) can hand back
/// a controller. The web iframe path (`<iframe>` has no controller) and
/// the Linux external-launcher fallback both run without one. Callers
/// that need controller-backed execution — e.g. `ControlledEmbedTile`'s
/// inline Run — use this to make the no-controller state first-class:
/// disable Run and show an "open externally" affordance instead of
/// always failing with a controller-missing error.
///
/// Pass [target] to test a specific branch; omit it to consult the live
/// [`webViewTargetResolver`] seam.
bool webViewTargetSupportsController([WebViewTarget? target]) {
  final resolved = target ?? webViewTargetResolver();
  return switch (resolved) {
    _WebViewTargetInApp() => true,
    _WebViewTargetWeb() => false,
    _WebViewTargetLinux() => false,
  };
}

/// Renders the resolved embed URL, picking the platform-appropriate
/// renderer. Stateless — state lives in the chosen child widget.
class WebViewPanel extends StatelessWidget {
  const WebViewPanel({
    required this.resolution,
    this.userAgent,
    this.viewportSize,
    this.onControllerReady,
    this.debugTargetOverride,
    this.transformToolsEmbed = false,
    this.showTransformToolsLink = true,
    this.deferWebLoad = false,
    this.boardTile = false,
    super.key,
  });

  final EmbedResolutionDto resolution;

  /// Explicit user-agent string for the in-app webview.
  /// `null` means the browser default. Pass [kMobileUserAgent] for mobile
  /// rendering. Ignored on the web target — iframes inherit the host UA.
  final String? userAgent;

  /// When non-null, the selected webview renderer is wrapped in a
  /// `SizedBox(width: viewportSize.width, height: viewportSize.height)`.
  /// This pins the layout viewport to a specific dimension, useful for
  /// mobile/tablet emulation. Ignored on the web target.
  final Size? viewportSize;

  /// Capture the live `WebViewController` (in-app webview path only).
  /// Controlled Embed uses this to drive selectors via JavaScript.
  /// Ignored on web (iframe has no controller).
  final void Function(WebViewController)? onControllerReady;

  /// Forces a specific renderer in widget tests. `null` (production
  /// default) defers to [`webViewTargetResolver`].
  final WebViewTarget? debugTargetOverride;

  /// True only for the built-in passive Transform.tools pin.
  final bool transformToolsEmbed;
  final bool showTransformToolsLink;

  /// Wait for the user to open the external document on the Dev board.
  /// Only the built-in Transform.tools iframe uses this on the web target.
  final bool deferWebLoad;
  final bool boardTile;

  @override
  Widget build(BuildContext context) {
    final target = debugTargetOverride ?? webViewTargetResolver();
    return switch (target) {
      _WebViewTargetWeb() => _IframeWithTimeout(
        url: resolution.url,
        transformToolsEmbed: transformToolsEmbed,
        showTransformToolsLink: showTransformToolsLink,
        deferWebLoad: deferWebLoad,
        boardTile: boardTile,
      ),
      _WebViewTargetInApp() => _InAppWebView(
        url: resolution.url,
        userAgent: userAgent,
        viewportSize: viewportSize,
        onControllerReady: onControllerReady,
      ),
      _WebViewTargetLinux() => _LinuxFallback(
        url: resolution.url,
        userAgent: userAgent,
        onControllerReady: onControllerReady,
      ),
    };
  }
}

class _InAppWebView extends StatefulWidget {
  const _InAppWebView({
    required this.url,
    required this.userAgent,
    required this.viewportSize,
    required this.onControllerReady,
  });
  final String url;
  final String? userAgent;
  final Size? viewportSize;
  final void Function(WebViewController)? onControllerReady;

  @override
  State<_InAppWebView> createState() => _InAppWebViewState();
}

class _InAppWebViewState extends State<_InAppWebView> {
  WebViewController? _controller;
  String _lastUrl = '';
  String? _lastUserAgent;
  Size? _lastViewportSize;

  bool get _isProduction =>
      identical(desktopWebViewBuilder, _defaultDesktopWebViewBuilder);

  Future<void> _loadRequest({required bool resetController}) async {
    if (resetController || _controller == null) {
      _controller = WebViewController();
    }
    final controller = _controller!;
    final url = widget.url;
    final userAgent = widget.userAgent;
    final onControllerReady = widget.onControllerReady;
    await _configureAndLoadController(
      controller: controller,
      url: url,
      userAgent: userAgent,
      onPageFinished: onControllerReady == null
          ? null
          : () => onControllerReady(controller),
      isCurrent: () => mounted && _controller == controller && _lastUrl == url,
    );
  }

  @override
  void initState() {
    super.initState();
    _lastUrl = widget.url;
    _lastUserAgent = widget.userAgent;
    _lastViewportSize = widget.viewportSize;
    if (_isProduction) {
      unawaited(_loadRequest(resetController: true));
    }
  }

  @override
  void didUpdateWidget(_InAppWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final urlChanged = widget.url != _lastUrl;
    final uaChanged = widget.userAgent != _lastUserAgent;
    if (urlChanged || uaChanged) {
      _lastUrl = widget.url;
      _lastUserAgent = widget.userAgent;
      _lastViewportSize = widget.viewportSize;
      if (_isProduction) {
        unawaited(_loadRequest(resetController: urlChanged || uaChanged));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = _isProduction && _controller != null
        ? WebViewWidget(
            key: const Key('webview-panel-inappwebview'),
            controller: _controller!,
          )
        : desktopWebViewBuilder(
            _lastUrl,
            _lastUserAgent,
            widget.onControllerReady,
          );
    final vp = _lastViewportSize;
    if (vp != null) {
      return SizedBox(width: vp.width, height: vp.height, child: child);
    }
    return child;
  }
}

const _transformToolsUrl = 'https://transform.tools/json-to-typescript';

@visibleForTesting
bool Function() credentiallessSupported = () =>
    IframePlatformView.supportsCredentialless;

class _IframeWithTimeout extends ConsumerStatefulWidget {
  const _IframeWithTimeout({
    required this.url,
    required this.transformToolsEmbed,
    required this.showTransformToolsLink,
    required this.deferWebLoad,
    required this.boardTile,
  });
  final String url;
  final bool transformToolsEmbed;
  final bool showTransformToolsLink;
  final bool deferWebLoad;
  final bool boardTile;

  @override
  ConsumerState<_IframeWithTimeout> createState() => _IframeWithTimeoutState();
}

class _IframeWithTimeoutState extends ConsumerState<_IframeWithTimeout> {
  IframeLoadObserver? _observer;
  IframeMount? _iframe;
  final _inlineActionFocus = FocusNode();

  bool get _isTransformTools =>
      widget.transformToolsEmbed && widget.url == _transformToolsUrl;
  bool get _canEmbed => !_isTransformTools || credentiallessSupported();
  bool get _opensOnRequest => _isTransformTools && widget.deferWebLoad;
  IframeLoadState _state = const IframeLoading();
  StreamSubscription<IframeLoadState>? _sub;

  @override
  void initState() {
    super.initState();
    if (!_opensOnRequest) _startIframe();
  }

  void _startIframe() {
    if (!_canEmbed || _iframe != null) return;
    final observer = IframeLoadObserver(timeout: kIframeLoadTimeout);
    _state = observer.state;
    _observer = observer;
    _sub = observer.changes.listen((next) {
      if (!mounted || _observer != observer) return;
      setState(() {
        _state = next;
        if (_opensOnRequest && next is IframeTimeout) _stopIframe();
      });
    });
    _iframe = _opensOnRequest
        ? embedIframeFactory.mountToggleableCredentialless(
            widget.url,
            onLoad: observer.notifyLoaded,
          )
        : embedIframeFactory.mountRegistered(
            widget.url,
            credentialless: _isTransformTools,
            onLoad: observer.notifyLoaded,
          );
  }

  void _stopIframe() {
    _iframe?.dispose();
    _iframe = null;
    _sub?.cancel();
    _sub = null;
    _observer?.dispose();
    _observer = null;
  }

  @override
  void didUpdateWidget(_IframeWithTimeout oldWidget) {
    super.didUpdateWidget(oldWidget);
    final openedOnRequest =
        oldWidget.transformToolsEmbed &&
        oldWidget.url == _transformToolsUrl &&
        oldWidget.deferWebLoad;
    if (widget.url != oldWidget.url ||
        widget.transformToolsEmbed != oldWidget.transformToolsEmbed ||
        _opensOnRequest != openedOnRequest) {
      _stopIframe();
      _state = const IframeLoading();
      if (!_opensOnRequest) _startIframe();
    }
  }

  @override
  void dispose() {
    _inlineActionFocus.dispose();
    _stopIframe();
    super.dispose();
  }

  Future<void> _openExternally() async {
    final uri = Uri.tryParse(widget.url);
    if (uri == null) return;
    await webViewPanelLauncher(uri);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final iframe = _iframe;
    if (_isTransformTools && iframe != null) {
      // Keep the frame connected while hiding it under a covering route so
      // its in-progress editor state survives opening another surface.
      iframe.setVisible(ModalRoute.of(context)?.isCurrent != false);
    }
    if (_opensOnRequest) return _buildTransformToolsTile(context);
    if (_isTransformTools) {
      return Column(
        key: const Key('webview-panel-iframe'),
        children: [
          Expanded(child: iframe?.view ?? const SizedBox.expand()),
          if (widget.showTransformToolsLink)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('webview-panel-open-externally'),
                onPressed: _openExternally,
                child: Text(t(ref, 'embed.open_externally')),
              ),
            ),
        ],
      );
    }
    return Stack(
      key: const Key('webview-panel-iframe'),
      children: [
        if (iframe != null) Positioned.fill(child: iframe.view),
        if (_state is IframeTimeout)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              color: tokens.warn.withValues(alpha: 0.95),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t(ref, 'embed.load_failed_hint'),
                        style: TextStyle(color: tokens.onWarn),
                      ),
                    ),
                    TextButton(
                      key: const Key('webview-panel-open-externally'),
                      onPressed: _openExternally,
                      child: Text(t(ref, 'embed.open_externally')),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _toggleTransformTools() {
    final restoreFocus = _inlineActionFocus.hasFocus;
    setState(_iframe == null ? _startIframe : _stopIframe);
    if (restoreFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inlineActionFocus.requestFocus();
      });
    }
  }

  Widget _buildTransformToolsTile(BuildContext context) {
    const panelKey = Key('webview-panel-iframe');
    final tokens = context.upeg;
    final iframe = _iframe;
    final canEmbed = _canEmbed;
    final textTheme = Theme.of(context).textTheme;
    final secondary = textTheme.bodySmall?.copyWith(color: tokens.fg2);
    final hintKey = !canEmbed
        ? 'embed.transform_tools.inline_unavailable'
        : _state is IframeTimeout
        ? 'embed.transform_tools.load_failed'
        : null;
    if (widget.boardTile) {
      return _buildTransformToolsBoardTile(
        panelKey,
        tokens,
        secondary,
        hintKey,
      );
    }
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final actionRow = Padding(
      key: const Key('webview-panel-inline-actions'),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          if (widget.showTransformToolsLink)
            Flexible(
              child: TextButton.icon(
                key: const Key('webview-panel-open-externally'),
                style: buttonStyle,
                onPressed: _openExternally,
                icon: const Icon(Icons.open_in_new_outlined, size: 16),
                label: Text(
                  t(ref, 'embed.transform_tools.open_browser'),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          if (canEmbed)
            Flexible(
              child: TextButton(
                key: const Key('webview-panel-toggle-inline'),
                style: buttonStyle,
                focusNode: _inlineActionFocus,
                onPressed: _toggleTransformTools,
                child: Text(
                  t(
                    ref,
                    iframe == null
                        ? 'embed.transform_tools.open_inline'
                        : 'embed.transform_tools.close_inline',
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
            ),
        ],
      ),
    );
    if (iframe == null) {
      return Column(
        key: panelKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.language_outlined, size: 20, color: tokens.fg2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Transform.tools', style: textTheme.titleSmall),
                        Semantics(
                          liveRegion: hintKey != null,
                          child: Text(
                            t(ref, hintKey ?? 'embed.transform_tools.purpose'),
                            style: secondary,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actionRow,
        ],
      );
    }
    return Column(
      key: panelKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: iframe.view),
        if (_state is IframeLoading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Semantics(
              liveRegion: true,
              child: Text(
                t(ref, 'embed.transform_tools.loading'),
                style: secondary,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
          ),
        actionRow,
      ],
    );
  }

  Widget _buildTransformToolsBoardTile(
    Key panelKey,
    UpegTokens tokens,
    TextStyle? secondary,
    String? hintKey,
  ) {
    final iframe = _iframe;
    final compactAction = TextButton.styleFrom(
      minimumSize: const Size(0, 36),
      visualDensity: VisualDensity.standard,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      foregroundColor: tokens.fg,
      textStyle: Theme.of(context).textTheme.labelMedium,
    );
    final actions = Wrap(
      key: const Key('webview-panel-inline-actions'),
      spacing: 8,
      children: [
        if (_canEmbed)
          TextButton(
            key: const Key('webview-panel-toggle-inline'),
            style: compactAction.copyWith(
              backgroundColor: WidgetStatePropertyAll(tokens.activeBg),
              foregroundColor: WidgetStatePropertyAll(tokens.activeFg),
            ),
            focusNode: _inlineActionFocus,
            onPressed: _toggleTransformTools,
            child: Text(
              t(
                ref,
                iframe == null
                    ? 'embed.transform_tools.open_inline'
                    : 'embed.transform_tools.close_inline',
              ),
            ),
          ),
        if (widget.showTransformToolsLink)
          TextButton.icon(
            key: const Key('webview-panel-open-externally'),
            style: compactAction,
            onPressed: _openExternally,
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.arrow_outward_rounded, size: 15),
            label: Text(t(ref, 'embed.transform_tools.open_browser')),
          ),
      ],
    );
    final description = Semantics(
      liveRegion: hintKey != null || iframe != null,
      child: Text(
        t(
          ref,
          hintKey ??
              (iframe != null
                  ? 'embed.transform_tools.loading'
                  : 'embed.transform_tools.purpose'),
        ),
        style: secondary?.copyWith(fontSize: 15, color: tokens.fg3),
      ),
    );
    return Padding(
      key: panelKey,
      padding: const EdgeInsets.fromLTRB(
        UpegSizing.pinInset,
        10,
        UpegSizing.pinInset,
        16,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (iframe != null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: iframe.view),
                if (_state is IframeLoading) description,
                Flexible(child: SingleChildScrollView(child: actions)),
              ],
            );
          }
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                spacing: 8,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [description, actions],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Linux fallback — opens the resolved URL in the system browser.
///
/// `webview_all` has no Linux backend; rather than crashing, this widget
/// presents an "open externally" button so the user can still view the
/// embed content. SoC: this widget owns nothing but the launcher call.
class _LinuxFallback extends ConsumerWidget {
  const _LinuxFallback({
    required this.url,
    this.userAgent,
    required this.onControllerReady,
  });

  final String url;
  final String? userAgent;
  final void Function(WebViewController)? onControllerReady;

  /// No controller available on the Linux fallback path. We return the
  /// resolved URL via this stub; callers should check [onControllerReady]
  /// nullability upstream.
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uri = Uri.tryParse(url);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (uri != null)
            TextButton(
              key: const Key('webview-panel-open-externally'),
              onPressed: () => webViewPanelLauncher(uri),
              child: Text(t(ref, 'embed.open_externally')),
            ),
        ],
      ),
    );
  }
}
