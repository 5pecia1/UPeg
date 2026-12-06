import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:upeg/src/platform/web_tool_home.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:web/web.dart' as web;

// Flutter's legacy navigator uses a synthetic entry to catch Back. Delegate
// ordinary navigation to that strategy but keep our shareable entries out of
// its popstate handling (which would otherwise discard them).
class ToolHistoryUrlStrategy extends ui_web.HashUrlStrategy {
  ToolHistoryUrlStrategy() {
    _history.basePath = web.window.location.pathname;
  }

  @override
  VoidCallback addPopStateListener(ui_web.PopStateListener fn) =>
      super.addPopStateListener((state) {
        if (!_history.handlePop() && !_history.reloadStaleEntry()) fn(state);
      });
}

/// Direct tool/directory documents already use browser-native Back.
void listenToToolDocumentHistory() {
  _history.basePath = web.window.location.pathname;
  web.window.addEventListener(
    'popstate',
    ((web.Event _) {
      if (!_history.handlePop()) _history.reloadStaleEntry();
    }).toJS,
  );
}

final _history = _ToolHistory();

/// An explicitly closed initial directory/tool document becomes home.
void refreshBaseToolHistoryMetadata() {
  if (_history._active == null) {
    _history._base = _DocumentMetadata.capture();
    _history.basePath = web.window.location.pathname;
  }
}

Future<void> pushToolSurface(
  BuildContext context,
  ToolDto tool,
  Route<void> Function() buildRoute,
) => pushPublishedToolSurface(context, publicToolById(tool.id), buildRoute);

Future<void> pushPublishedToolSurface(
  BuildContext context,
  WebToolEntry? entry,
  Route<void> Function() buildRoute,
) async {
  final navigator = Navigator.of(context);
  await _history.settled;
  if (!navigator.mounted || !context.mounted) return;
  final path = entry?.path;
  if (entry == null || path == null || path == web.window.location.pathname) {
    return navigator.push<void>(buildRoute());
  }
  return _history.push(navigator, entry, buildRoute);
}

class _ToolHistoryEntry {
  _ToolHistoryEntry(
    this.key,
    this.parent,
    this.navigator,
    this.entry,
    this.buildRoute,
  );

  final String key;
  final _ToolHistoryEntry? parent;
  final NavigatorState navigator;
  final WebToolEntry entry;
  final Route<void> Function() buildRoute;
  Route<void>? route;
}

/// Only opaque document-local keys are written to History.state. The route
/// factory stays in memory, never in the URL or browser history payload.
class _ToolHistory {
  final _entries = <String, _ToolHistoryEntry>{};
  final _session = DateTime.now().microsecondsSinceEpoch;
  int _serial = 0;
  _ToolHistoryEntry? _active;
  _DocumentMetadata? _base;
  Completer<void>? _pendingClose;
  bool _restoringOverlay = false;
  String basePath = web.window.location.pathname;

  Future<void> get settled => _pendingClose?.future ?? Future<void>.value();

  Future<void> push(
    NavigatorState navigator,
    WebToolEntry entry,
    Route<void> Function() buildRoute,
  ) {
    if (_active == null) _base = _DocumentMetadata.capture();
    // A new push truncates the browser's Forward branch. Drop its factories
    // (which may retain an invocation's in-memory draft and pin reference).
    final reachable = <String>{};
    for (var ancestor = _active; ancestor != null; ancestor = ancestor.parent) {
      reachable.add(ancestor.key);
    }
    _entries.removeWhere((key, _) => !reachable.contains(key));
    final route = buildRoute();
    final key = 'upeg-tool:$_session:${++_serial}';
    final next = _ToolHistoryEntry(key, _active, navigator, entry, buildRoute);
    _entries[key] = next;
    _active = next;
    web.window.history.pushState(key.toJS, '', entry.path);
    _DocumentMetadata.tool(entry).apply();
    return _open(next, route);
  }

  Future<void> _open(_ToolHistoryEntry entry, [Route<void>? prepared]) async {
    final route = prepared ?? entry.buildRoute();
    entry.route = route;
    await entry.navigator.push<void>(route);
    // Browser Back may already have moved _active to another entry.
    if (entry.route != route) return;
    entry.route = null;
    if (_active != entry) return;
    final closing = Completer<void>();
    _pendingClose = closing;
    web.window.history.back();
    await closing.future;
  }

  String? get _stateKey {
    final state = web.window.history.state;
    if (state == null || !state.isA<JSString>()) return null;
    return (state as JSString).toDart;
  }

  _ToolHistoryEntry? get _target => _entries[_stateKey];

  /// Reloaded same-document entries keep their browser history, but cannot
  /// restore the preceding document's route factories. Load the actual static
  /// document at that path rather than leaving an initial tool on a home URL.
  bool reloadStaleEntry() {
    if (web.window.location.pathname == basePath) return false;
    web.window.location.reload();
    return true;
  }

  bool handlePop() {
    final target = _target;
    final previous = _active;
    if (target == null && previous == null) return false;
    if (_restoringOverlay) {
      _restoringOverlay = false;
      return true;
    }

    // Preserve the normal Back behavior of transient routes (palette,
    // settings, nested non-shareable flows) above a tracked tool.
    final route = previous?.route;
    if (_pendingClose == null &&
        route != null &&
        route.isActive &&
        !route.isCurrent &&
        target != previous) {
      previous!.navigator.pop();
      _restoringOverlay = true;
      web.window.history.forward();
      return true;
    }

    if (previous == target) return true;
    final ancestors = <_ToolHistoryEntry>{};
    for (var item = target; item != null; item = item.parent) {
      ancestors.add(item);
    }
    var common = previous;
    while (common != null && !ancestors.contains(common)) {
      common = common.parent;
    }

    // Switch the logical destination before popping Flutter routes so their
    // completion callbacks cannot initiate a second browser Back.
    _active = target;
    for (var item = previous; item != common; item = item.parent) {
      final current = item!.route;
      item.route = null;
      if (current?.isActive == true) {
        item.navigator.popUntil((candidate) => candidate == current);
        item.navigator.pop();
      }
    }
    final reopen = <_ToolHistoryEntry>[];
    for (var item = target; item != common; item = item.parent) {
      reopen.add(item!);
    }
    for (final entry in reopen.reversed) {
      if (entry.navigator.mounted) unawaited(_open(entry));
    }
    if (target == null) {
      _base?.apply();
    } else {
      _DocumentMetadata.tool(target.entry).apply();
    }
    final closing = _pendingClose;
    _pendingClose = null;
    closing?.complete();
    return true;
  }
}

class _DocumentMetadata {
  _DocumentMetadata(this.title, this.canonical, this.values);

  static const _names = [
    'description',
    'upeg-document-title',
    'upeg-tool-id',
    'upeg-requires-host',
  ];
  final String title;
  final String? canonical;
  final Map<String, String?> values;

  factory _DocumentMetadata.capture() => _DocumentMetadata(
    web.document.title,
    web.document.querySelector('link[rel="canonical"]')?.getAttribute('href'),
    {
      for (final name in _names)
        name: web.document
            .querySelector('meta[name="$name"]')
            ?.getAttribute('content'),
    },
  );

  factory _DocumentMetadata.tool(WebToolEntry entry) {
    final title = '${entry.title} | upeg';
    return _DocumentMetadata(title, canonicalToolUrl(entry.id), {
      'description': entry.description,
      'upeg-document-title': title,
      'upeg-tool-id': entry.id,
      'upeg-requires-host': '${entry.requiresHost}',
    });
  }

  void apply() {
    web.document.title = title;
    final link = web.document.querySelector('link[rel="canonical"]');
    if (canonical != null) link?.setAttribute('href', canonical!);
    for (final item in values.entries) {
      final name = item.key;
      final existing = web.document.querySelector('meta[name="$name"]');
      if (item.value == null) {
        existing?.remove();
      } else {
        final element = existing ?? web.document.createElement('meta');
        element.setAttribute('name', name);
        element.setAttribute('content', item.value!);
        if (existing == null) web.document.head?.append(element);
      }
    }
  }
}
