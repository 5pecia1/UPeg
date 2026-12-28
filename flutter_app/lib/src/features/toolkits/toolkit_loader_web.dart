library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:upeg/src/features/toolkits/toolkit_loader_contract.dart';

final class BrowserToolkitWorkerClient implements ToolkitWorkerClient {
  const BrowserToolkitWorkerClient();

  @override
  Future<ToolkitCatalogDescriptor> sync({
    required String catalogUrl,
    required String abiDigest,
  }) async {
    final response = await _readResponse(
      _sync(
        <String, Object?>{
              'catalogUrl': catalogUrl,
              'abiDigest': abiDigest,
            }.jsify()!
            as JSObject,
      ),
      ToolkitFailureKind.catalog,
    );
    final catalog = response['catalog'];
    if (catalog is! Map) {
      throw const ToolkitWorkerFailure(ToolkitFailureKind.catalog);
    }
    return ToolkitCatalogDescriptor.fromJson(
      Map<String, Object?>.from(catalog),
    );
  }

  @override
  Future<String> dispatch({
    required ToolkitCatalogDescriptor catalog,
    required String toolkitId,
    required String toolId,
    required String argsJson,
    ToolkitLoadProgress? onProgress,
  }) async {
    final response = await _readResponse(
      _dispatch(
        <String, Object?>{
              'catalogDigest': catalog.digest,
              'toolkitId': toolkitId,
              'toolId': toolId,
              'argsJson': argsJson,
            }.jsify()!
            as JSObject,
        onProgress == null
            ? null
            : ((JSAny? event) {
                final decoded = _objectFromJs(event);
                onProgress(
                  ToolkitLoadUpdate(
                    state: decoded['state'] as String? ?? 'downloading',
                    loaded: decoded['loaded'] as int? ?? 0,
                    total: decoded['total'] as int? ?? 0,
                  ),
                );
              }).toJS,
      ),
      ToolkitFailureKind.execution,
    );
    final result = response['resultJson'];
    if (result is! String) {
      throw const ToolkitWorkerFailure(ToolkitFailureKind.execution);
    }
    return result;
  }

  Future<Map<String, Object?>> _readResponse(
    JSPromise<JSAny?> promise,
    ToolkitFailureKind invalidResponseKind,
  ) async {
    ToolkitWorkerFailure? failure;
    final value = await _WorkerPromise(promise)
        .recover(
          ((JSAny? error) {
            final code = error != null && error.isA<JSObject>()
                ? (error as JSObject).getProperty<JSAny?>('code'.toJS).dartify()
                : null;
            failure = ToolkitWorkerFailure(
              ToolkitFailureKind.fromWorkerCode(code is String ? code : null),
            );
            return null;
          }).toJS,
        )
        .toDart;
    if (failure case final error?) throw error;
    try {
      return _objectFromJs(value);
    } on FormatException {
      throw ToolkitWorkerFailure(invalidResponseKind);
    }
  }

  Map<String, Object?> _objectFromJs(JSAny? value) {
    final decoded = value.dartify();
    if (decoded is! Map) {
      throw const FormatException('Invalid toolkit worker response.');
    }
    return Map<String, Object?>.from(decoded);
  }
}

@JS('UpegToolkitLoader.sync')
external JSPromise<JSAny?> _sync(JSObject options);

@JS('UpegToolkitLoader.dispatch')
external JSPromise<JSAny?> _dispatch(JSObject options, JSFunction? onProgress);

extension type _WorkerPromise(JSPromise<JSAny?> _) {
  @JS('catch')
  external JSPromise<JSAny?> recover(JSFunction onRejected);
}
