/// Mounts iframe views on the web target.
///
/// Ordinary embeds use their existing view registration. The repeatedly
/// opened Dev board embed uses its own shared platform factory and per-view
/// cleanup. Tests can replace this adapter without creating browser elements.
library;

import 'package:flutter/widgets.dart';

import 'package:upeg/src/widgets/_iframe_platform_view_stub.dart'
    if (dart.library.html) 'package:upeg/src/widgets/_iframe_platform_view_web.dart';

/// View-type prefix for the existing per-mount registration path.
const String _kEmbedIframeViewTypePrefix = 'embed-iframe';

/// A single view attempt. Closing it releases the document and its callbacks.
typedef IframeMount = ({
  Widget view,
  ValueChanged<bool> setVisible,
  VoidCallback dispose,
});

/// Strategy for registering an iframe platform view. Tests inject a
/// recording fake; production wires the real `dart:ui_web` registry.
abstract class IframeFactory {
  const IframeFactory();

  /// Register a platform view backed by an `<iframe src="$url">` and
  /// return the view-type identifier the caller can mount via
  /// `HtmlElementView(viewType: ...)`.
  ///
  /// The production adapter uses a fresh view type per registration.
  /// `onLoad` lets the owning panel settle its observer.
  String register(String url, {void Function()? onLoad});

  String registerCredentialless(String url, {void Function()? onLoad}) =>
      register(url, onLoad: onLoad);

  IframeMount mountRegistered(
    String url, {
    required bool credentialless,
    required VoidCallback onLoad,
  }) {
    final viewType = credentialless
        ? registerCredentialless(url, onLoad: onLoad)
        : register(url, onLoad: onLoad);
    return (
      view: IframePlatformView.buildEmbedView(viewType),
      setVisible: (visible) => IframePlatformView.setVisible(viewType, visible),
      dispose: () => IframePlatformView.forget(viewType),
    );
  }

  IframeMount mountToggleableCredentialless(
    String url, {
    required VoidCallback onLoad,
  }) => IframePlatformView.mountToggleableCredentialless(url, onLoad: onLoad);
}

/// Production factory — registers a real `<iframe>` element via
/// `dart:ui_web`'s platform-view registry. Only safe to invoke on web;
/// desktop callers must gate on `kIsWeb` upstream (see `EmbedPanel`).
class DartUiWebIframeFactory extends IframeFactory {
  const DartUiWebIframeFactory();

  /// Monotonic counter for minting collision-free view types.
  /// Each mount gets a fresh type — `prefix-<counter>` — so the same
  /// URL rendered twice produces different view types and avoids the
  /// `registerViewFactory` "already registered" edge case.
  static int _nextId = 0;

  @override
  String register(String url, {void Function()? onLoad}) {
    final viewType = '$_kEmbedIframeViewTypePrefix-${_nextId++}';
    registerView(viewType, url, onLoad: onLoad);
    return viewType;
  }

  @override
  String registerCredentialless(String url, {void Function()? onLoad}) {
    final viewType = '$_kEmbedIframeViewTypePrefix-${_nextId++}';
    IframePlatformView.registerIframeView(
      viewType,
      url,
      onLoad: onLoad,
      credentialless: true,
    );
    return viewType;
  }

  /// Platform-registration seam. Production wires the real
  /// `dart:ui_web` registry; tests override this to record without
  /// hitting the desktop stub (which throws "web-only").
  ///
  /// The conditional-import wrapper picks the web impl when
  /// `dart.library.html` is true. On desktop the stub throws — but
  /// production never gets here (WebViewPanel routes desktop to
  /// `InAppWebView` instead) and tests override either
  /// `embedIframeFactory` or this method.
  @protected
  void registerView(String viewType, String url, {void Function()? onLoad}) {
    IframePlatformView.registerIframeView(viewType, url, onLoad: onLoad);
  }
}

/// Process-wide iframe factory. Production code reads this global and
/// gets the default [DartUiWebIframeFactory]; tests overwrite it with
/// a recording fake (see `_RecordingIframeFactory` in the widget
/// tests) and restore the default in `tearDown`. Not annotated
/// `@visibleForTesting` because the production `EmbedPanel` build also
/// reads it — the seam is the variable itself, not the assignment.
IframeFactory embedIframeFactory = const DartUiWebIframeFactory();
