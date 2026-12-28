library;

enum ToolkitFailureKind {
  offline('offline_download_required', 'offline'),
  catalog('toolkit_catalog_failed', 'catalog_failed'),
  offlineCatalog('offline_catalog_required', 'catalog_failed'),
  download('toolkit_load_failed', 'failed'),
  initialization('toolkit_initialization_failed', 'initialization_failed'),
  execution('toolkit_execution_failed', 'execution_failed'),
  unavailable('toolkit_unavailable', 'unavailable');

  const ToolkitFailureKind(this.code, this.status);

  final String code;
  final String status;
  String get messageKey => 'desktop.status.toolkit_$status';

  bool get canRetryDownload => this == offline || this == download;

  static String? messageKeyForCanonicalCode(String? code) {
    for (final kind in values) {
      if (kind.code == code) return kind.messageKey;
    }
    return null;
  }

  static ToolkitFailureKind fromWorkerCode(String? code) => switch (code) {
    'offline_catalog_required' => offlineCatalog,
    'offline_download_required' => offline,
    'catalog_failed' ||
    'catalog_not_loaded' ||
    'invalid_catalog' ||
    'incompatible_catalog' => catalog,
    'download_failed' ||
    'integrity_failed' ||
    'toolkit_load_failed' => download,
    'invalid_toolkit' || 'toolkit_initialization_failed' => initialization,
    'toolkit_execution_failed' || 'invalid_toolkit_result' => execution,
    _ => unavailable,
  };
}

final class ToolkitWorkerFailure implements Exception {
  const ToolkitWorkerFailure(this.kind);

  final ToolkitFailureKind kind;
}

typedef ToolkitLoadProgress = void Function(ToolkitLoadUpdate update);

final class ToolkitLoadUpdate {
  const ToolkitLoadUpdate({
    required this.state,
    required this.loaded,
    required this.total,
  });

  final String state;
  final int loaded;
  final int total;
}

final class ToolkitCatalogDescriptor {
  const ToolkitCatalogDescriptor({
    required this.digest,
    required this.toolkitByToolId,
  });

  final String digest;
  final Map<String, String> toolkitByToolId;

  factory ToolkitCatalogDescriptor.fromJson(Map<String, Object?> json) {
    final digest = json['catalog_digest'];
    final rawToolkits = json['toolkits'];
    if (digest is! String || rawToolkits is! List) {
      throw const FormatException('Invalid toolkit catalog.');
    }
    final byToolId = <String, String>{};
    for (final rawToolkit in rawToolkits) {
      if (rawToolkit is! Map) continue;
      final toolkitId = rawToolkit['id'];
      final tools = rawToolkit['tools'];
      if (toolkitId is! String || tools is! List || rawToolkit['web'] == null) {
        continue;
      }
      for (final rawTool in tools) {
        if (rawTool is Map &&
            rawTool['id'] is String &&
            (rawTool['surfaces'] == null ||
                (rawTool['surfaces'] is List &&
                    (rawTool['surfaces'] as List).contains('Pwa')))) {
          byToolId[rawTool['id'] as String] = toolkitId;
        }
      }
    }
    return ToolkitCatalogDescriptor(
      digest: digest,
      toolkitByToolId: Map<String, String>.unmodifiable(byToolId),
    );
  }
}

abstract interface class ToolkitWorkerClient {
  Future<ToolkitCatalogDescriptor> sync({
    required String catalogUrl,
    required String abiDigest,
  });

  Future<String> dispatch({
    required ToolkitCatalogDescriptor catalog,
    required String toolkitId,
    required String toolId,
    required String argsJson,
    ToolkitLoadProgress? onProgress,
  });
}
