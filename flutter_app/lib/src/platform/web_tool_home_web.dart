import 'dart:js_interop';
import 'dart:convert';
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

import 'package:upeg/src/platform/web_tool_entry.dart';
import 'package:upeg/src/platform/web_tool_history_web.dart';

const _homeTitle = 'UPeg | Universal Pegboard';
const _titleSuffix = ' | upeg';
const _homeDescription =
    'Build a pegboard of tools with UPeg. Browse converters, formatters, file utilities, and more.';

String? _meta(String name) =>
    web.document.querySelector('meta[name="$name"]')?.getAttribute('content');

final Map<String, dynamic>? _publicCatalogue = () {
  final raw = _meta('upeg-public-catalog');
  if (raw == null) return null;
  try {
    return jsonDecode(raw) as Map<String, dynamic>;
  } on Object {
    return null;
  }
}();

WebToolEntry? publicToolById(String id) {
  try {
    final entry = _publicCatalogue?[id] as Map<String, dynamic>?;
    if (entry != null) {
      return WebToolEntry(
        id: id,
        title: entry['title'] as String,
        description: entry['description'] as String,
        path: entry['path'] as String,
        requiresHost: entry['requiresHost'] as bool,
      );
    }
    // Older published documents can validate their own canonical URL even if
    // the catalogue asset is unavailable. Do not infer publication from an ID.
    if (_publicCatalogue != null || _meta('upeg-tool-id') != id) return null;
    final canonical = web.document
        .querySelector('link[rel="canonical"]')
        ?.getAttribute('href');
    final uri = canonical == null ? null : Uri.tryParse(canonical);
    final slug = id.replaceAll('_', '-').replaceAll('.', '/');
    if (uri == null ||
        uri.origin != 'https://upeg.5pecia1.dev' ||
        uri.path != '/tools/$slug/' ||
        uri.hasQuery ||
        uri.hasFragment ||
        web.window.location.pathname != uri.path) {
      return null;
    }
    final entryDocument = webToolEntry;
    if (entryDocument == null) return null;
    return WebToolEntry(
      id: id,
      title: entryDocument.title,
      description: entryDocument.description,
      requiresHost: entryDocument.requiresHost,
      path: uri.path,
    );
  } on Object {
    return null;
  }
}

final List<WebToolEntry> publishedWebTools = List.unmodifiable([
  for (final id in _publicCatalogue?.keys ?? const <String>[])
    ?publicToolById(id),
]);

String? canonicalToolUrl(String id) {
  final path = publicToolById(id)?.path;
  return path == null ? null : 'https://upeg.5pecia1.dev$path';
}

WebToolEntry? _initialTool;
bool _initialDirectory = false;
bool _initialHome = false;

WebToolEntry? get webToolEntry => _initialTool;

WebToolEntry? _readWebToolEntry() {
  if (!web.window.location.pathname.startsWith('/tools/')) return null;
  final id = _meta('upeg-tool-id');
  if (id == null || id.isEmpty) return null;
  final title = _meta('upeg-document-title') ?? web.document.title;
  return WebToolEntry(
    id: id,
    title: title.endsWith(_titleSuffix)
        ? title.substring(0, title.length - _titleSuffix.length)
        : title,
    description: _meta('description') ?? '',
    requiresHost: _meta('upeg-requires-host') == 'true',
  );
}

bool get isWebToolDirectory => _initialDirectory;

String? get webDocumentTitle => web.window.location.pathname == '/'
    ? _homeTitle
    : _meta('upeg-document-title') ?? web.document.title;

void configureWebToolHistory() {
  // Public URLs are browser documents. Keep Back between those documents
  // instead of letting Navigator insert a synthetic entry to pop the modal.
  _initialTool = _readWebToolEntry();
  _initialDirectory = web.window.location.pathname == '/tools/';
  _initialHome = _meta('upeg-document-title') == _homeTitle;
  if (_initialTool != null || _initialDirectory) {
    ui_web.urlStrategy = null;
    listenToToolDocumentHistory();
  } else {
    ui_web.urlStrategy = ToolHistoryUrlStrategy();
  }
}

void openWebToolDirectory() => web.window.location.assign('/tools/');

void replaceWebToolLocationWithHome() {
  _initialTool = null;
  _initialDirectory = false;
  final history = web.window.history;
  history.replaceState(history.state, '', '/');
  web.document.title = _homeTitle;
  final canonical = web.document.querySelector('link[rel="canonical"]');
  if (canonical != null) {
    final location = Uri.parse(canonical.getAttribute('href')!);
    canonical.setAttribute('href', location.resolve('/').toString());
  }
  web.document
      .querySelector('meta[name="description"]')
      ?.setAttribute('content', _homeDescription);
  for (final name in [
    'upeg-tool-id',
    'upeg-requires-host',
    'upeg-document-title',
  ]) {
    web.document.querySelector('meta[name="$name"]')?.remove();
  }
  refreshBaseToolHistoryMetadata();
}

void Function() whenWebToolDirectoryRestored(void Function() onRestore) {
  final listener = ((web.PageTransitionEvent event) {
    if (event.persisted && web.window.location.pathname == '/tools/') {
      onRestore();
    }
  }).toJS;
  web.window.addEventListener('pageshow', listener);
  return () => web.window.removeEventListener('pageshow', listener);
}

void signalWebToolReady() =>
    web.window.dispatchEvent(web.Event('upeg-tool-ready'));
void signalWebToolError() =>
    web.window.dispatchEvent(web.Event('upeg-tool-error'));

bool get isWebHomeDocument => _initialHome;

void signalWebHomeReady() =>
    web.window.dispatchEvent(web.Event('upeg-home-ready'));
void signalWebHomeError() =>
    web.window.dispatchEvent(web.Event('upeg-home-error'));
