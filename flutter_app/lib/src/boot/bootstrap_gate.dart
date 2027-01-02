/// Flutter-only first frame while desktop plugins and the Rust bridge start.
library;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:upeg/src/platform/web_tool_home.dart';
import 'package:upeg/src/brand/startup_logo.dart';
import 'package:upeg/src/pages/splash_page.dart';
import 'package:upeg/src/state/accent.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/theme/workbench_palette.dart';

sealed class BootstrapOutcome {
  const BootstrapOutcome();
}

final class BootstrapReady extends BootstrapOutcome {
  const BootstrapReady();
}

final class BootstrapFailed extends BootstrapOutcome {
  const BootstrapFailed(this.error);

  final Object error;
}

class BootstrapGate extends StatelessWidget {
  const BootstrapGate({
    required this.outcome,
    required this.readyChild,
    super.key,
  });

  final Future<BootstrapOutcome> outcome;
  final Widget readyChild;

  @override
  Widget build(BuildContext context) {
    return StartupLogoSession(
      child: FutureBuilder<BootstrapOutcome>(
        future: outcome,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return _shell(const SplashPage());
          }
          if (snapshot.data is! BootstrapReady &&
              (webToolEntry != null || isWebHomeDocument)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (isWebHomeDocument) {
                signalWebHomeError();
              } else {
                signalWebToolError();
              }
            });
          }
          return switch (snapshot.data) {
            BootstrapReady() => readyChild,
            BootstrapFailed(:final error) => _shell(
              Scaffold(body: Center(child: Text('boot failed: $error'))),
            ),
            null => _shell(
              const Scaffold(body: Center(child: Text('boot failed'))),
            ),
          };
        },
      ),
    );
  }

  Widget _shell(Widget page) => MaterialApp(
    title: kIsWeb ? (webDocumentTitle ?? 'upeg') : 'upeg',
    theme: UpegTheme.forWorkbench(
      WorkbenchPalette.fallback,
      accent: kDefaultAccent,
      brightness: Brightness.light,
    ),
    debugShowCheckedModeBanner: false,
    home: page,
  );
}
