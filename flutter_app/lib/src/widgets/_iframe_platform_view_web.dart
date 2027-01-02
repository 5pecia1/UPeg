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

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

abstract class IframePlatformView {
  static final _iframes = <String, web.HTMLIFrameElement>{};
  static final _visibility = <String, bool>{};
  static final _toggleableViewType = _registerToggleableView();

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

  static String _registerToggleableView() {
    const viewType = 'upeg-toggleable-transform-tools-iframe';
    ui_web.platformViewRegistry.registerViewFactory(
      viewType,
      (int _) => _newFrame(credentialless: true),
    );
    return viewType;
  }

  static web.HTMLIFrameElement _newFrame({required bool credentialless}) {
    final iframe = web.HTMLIFrameElement();
    if (credentialless) {
      iframe.setProperty('credentialless'.toJS, true.toJS);
      iframe.title = 'Transform.tools JSON to TypeScript converter';
    }
    iframe.style
      ..border = 'none'
      ..width = '100%'
      ..height = '100%';
    return iframe;
  }

  /// The registered factory owns no mount state. Each view gets its own
  /// element, listener, and visibility, all released when it is closed.
  static ({Widget view, ValueChanged<bool> setVisible, VoidCallback dispose})
  mountToggleableCredentialless(String url, {required VoidCallback onLoad}) {
    web.HTMLIFrameElement? mountedFrame;
    VoidCallback? notifyLoad = onLoad;
    var visible = true;
    final loadListener = ((web.Event _) => notifyLoad?.call()).toJS;

    return (
      view: HtmlElementView(
        key: UniqueKey(),
        viewType: _toggleableViewType,
        onPlatformViewCreated: (viewId) {
          if (notifyLoad == null) {
            // Flutter's HTML view controller only disposes initialized views.
            // A view created after it was closed needs that disposal here.
            unawaited(
              SystemChannels.platform_views.invokeMethod<void>(
                'dispose',
                viewId,
              ),
            );
            return;
          }
          final frame =
              ui_web.platformViewRegistry.getViewById(viewId)
                  as web.HTMLIFrameElement;
          mountedFrame = frame;
          frame.style.visibility = visible ? 'visible' : 'hidden';
          frame.addEventListener('load', loadListener);
          frame.src = url;
        },
      ),
      setVisible: (next) {
        if (notifyLoad == null || visible == next) return;
        visible = next;
        mountedFrame?.style.visibility = next ? 'visible' : 'hidden';
      },
      dispose: () {
        notifyLoad = null;
        final frame = mountedFrame;
        mountedFrame = null;
        if (frame == null) return;
        frame.removeEventListener('load', loadListener);
        // Stop the child document now; Flutter disposes its platform wrapper.
        frame.remove();
      },
    );
  }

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
      final iframe = _newFrame(credentialless: credentialless)..src = url;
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
