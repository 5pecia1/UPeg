import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:upeg/src/theme/workbench_palette.dart';

const _preferenceKey = 'workbench_palette';

final workbenchPaletteProvider =
    NotifierProvider<WorkbenchPaletteController, WorkbenchPalette>(
      WorkbenchPaletteController.new,
    );

class WorkbenchPaletteController extends Notifier<WorkbenchPalette> {
  bool _selected = false;
  Future<void> _pendingWrite = Future<void>.value();

  @override
  WorkbenchPalette build() {
    unawaited(_restore());
    return WorkbenchPalette.fallback;
  }

  Future<void> _restore() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!ref.mounted || _selected) return;
      final saved = preferences.get(_preferenceKey);
      state = WorkbenchPalette.fromId(saved is String ? saved : null);
    } on Object {
      // The app can still paint and switch palettes in this session.
    }
  }

  Future<void> select(WorkbenchPalette palette) {
    _selected = true;
    state = palette;
    // Finish writes in selection order so rapid switches leave the last choice
    // saved even if an earlier platform write was slow.
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        final preferences = await SharedPreferences.getInstance();
        await preferences.setString(_preferenceKey, palette.id);
      } on Object {
        // The selection remains active when the platform cannot save it.
      }
    });
    return _pendingWrite;
  }
}
