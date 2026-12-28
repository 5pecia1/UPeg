@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:upeg/src/features/toolkits/toolkit_loader_contract.dart';
import 'package:upeg/src/features/toolkits/toolkit_loader_web.dart';

@JS('Promise.reject')
external JSPromise<JSAny?> _reject(JSAny? value);

void main() {
  test(
    'should read a nested JS catalog when syncing the browser client',
    () async {
      final originalLoader = globalContext['UpegToolkitLoader'];
      addTearDown(() => globalContext['UpegToolkitLoader'] = originalLoader);

      final catalog = <String, Object?>{
        'catalog_digest': 'a' * 64,
        'toolkits': <Object?>[
          <String, Object?>{
            'id': 'num',
            'web': <String, Object?>{'wasm': '/toolkits/num.wasm'},
            'tools': <Object?>[
              <String, Object?>{'id': 'num.hex_to_decimal'},
            ],
          },
        ],
      };
      final response = <String, Object?>{'catalog': catalog}.jsify();
      final loader = <String, Object?>{}.jsify()! as JSObject;
      loader['sync'] = ((JSAny? _) => Future<JSAny?>.value(response).toJS).toJS;
      globalContext['UpegToolkitLoader'] = loader;

      final synced = await const BrowserToolkitWorkerClient().sync(
        catalogUrl: '/toolkits/catalog.json',
        abiDigest: 'b' * 64,
      );

      expect(synced.digest, 'a' * 64);
      expect(synced.toolkitByToolId, {'num.hex_to_decimal': 'num'});
    },
  );

  for (final (code, kind, canRetryDownload) in [
    ('offline_catalog_required', ToolkitFailureKind.offlineCatalog, false),
    ('offline_download_required', ToolkitFailureKind.offline, true),
    ('download_failed', ToolkitFailureKind.download, true),
    ('integrity_failed', ToolkitFailureKind.download, true),
    ('toolkit_initialization_failed', ToolkitFailureKind.initialization, false),
    ('toolkit_execution_failed', ToolkitFailureKind.execution, false),
    ('invalid_toolkit_result', ToolkitFailureKind.execution, false),
    ('invalid_toolkit', ToolkitFailureKind.initialization, false),
    ('toolkit_failed', ToolkitFailureKind.unavailable, false),
  ]) {
    test(
      'should classify the failure when the worker rejects with $code',
      () async {
        final originalLoader = globalContext['UpegToolkitLoader'];
        addTearDown(() => globalContext['UpegToolkitLoader'] = originalLoader);
        final rejection = <String, Object?>{
          'code': code,
          'message': 'offline_download_required appears in untrusted text',
        }.jsify();
        final loader = <String, Object?>{}.jsify()! as JSObject;
        loader['dispatch'] = ((JSAny? options, JSAny? onProgress) {
          return _reject(rejection);
        }).toJS;
        globalContext['UpegToolkitLoader'] = loader;

        final result = const BrowserToolkitWorkerClient().dispatch(
          catalog: const ToolkitCatalogDescriptor(
            digest: 'catalog',
            toolkitByToolId: {'num.hex_to_decimal': 'num'},
          ),
          toolkitId: 'num',
          toolId: 'num.hex_to_decimal',
          argsJson: '{}',
        );

        await expectLater(
          result,
          throwsA(
            isA<ToolkitWorkerFailure>()
                .having((failure) => failure.kind, 'kind', kind)
                .having(
                  (failure) => failure.kind.canRetryDownload,
                  'download retry',
                  canRetryDownload,
                ),
          ),
        );
      },
    );
  }
}
