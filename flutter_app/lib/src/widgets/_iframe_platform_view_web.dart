/// Web-only impl for `IframePlatformView`. Loaded by Dart's
/// conditional-import lookup when `dart.library.html` is true (i.e.
/// web / wasm builds only). Desktop builds get
/// `_iframe_platform_view_stub.dart` instead.
///
/// `dart:ui_web` is the supported entry point for registering platform
/// view factories on the web target; the legacy `dart:ui` registry
/// was deprecated in Flutter 3.13.
library;

// This file is only loaded by the web conditional import; it never
// participates in desktop builds.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

abstract class IframePlatformView {
  static final _iframes = <String, web.HTMLIFrameElement>{};
  static final _visibility = <String, bool>{};

  static void setVisible(String viewType, bool visible) {
    _visibility[viewType] = visible;
    _iframes[viewType]?.style.visibility = visible ? 'visible' : 'hidden';
  }

  static void forget(String viewType) {
    _iframes.remove(viewType);
    _visibility.remove(viewType);
  }

  static bool get supportsCredentialless =>
      web.HTMLIFrameElement().hasProperty('credentialless'.toJS).toDart;

  /// `onLoad`, when supplied, is bound to the `<iframe>`'s `load`
  /// event so the caller's `IframeLoadObserver` can settle without
  /// needing to look up the element itself.
  static void registerIframeView(
    String viewType,
    String url, {
    void Function()? onLoad,
    bool credentialless = false,
  }) {
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int _) {
      final iframe = web.HTMLIFrameElement();
      if (credentialless) {
        iframe.setProperty('credentialless'.toJS, true.toJS);
        iframe.title = 'Transform.tools JSON to TypeScript converter';
      }
      iframe
        ..src = url
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%';
      if (credentialless) {
        _iframes[viewType] = iframe;
        iframe.style.visibility = (_visibility[viewType] ?? true)
            ? 'visible'
            : 'hidden';
      }
      if (onLoad != null) {
        iframe.onLoad.listen((_) => onLoad());
      }
      return iframe;
    });
  }

  static Widget buildEmbedView(String viewType) {
    return HtmlElementView(viewType: viewType);
  }
}
