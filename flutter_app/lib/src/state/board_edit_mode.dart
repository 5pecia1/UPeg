import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/state/current_board_provider.dart';
import 'package:upeg/src/state/move_mode_provider.dart';
import 'package:upeg/src/state/resize_mode_provider.dart';

/// Only the current board is being arranged. Position and size are saved
/// by the board mutations, independently of this view preference.
final boardEditingProvider = NotifierProvider<BoardEditing, bool>(
  BoardEditing.new,
);

class BoardEditing extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(currentBoardKeyProvider);
    return false;
  }

  void toggle() => state = !state;
  void finish() {
    ref.read(moveModeProvider.notifier).cancel();
    ref.read(resizeModeProvider.notifier).cancel();
    state = false;
  }
}

/// A keyboard preview also needs the original six columns. The toolbar
/// and canvas must always agree on whether Done exits that layout.
final boardArrangingProvider = Provider.autoDispose.family<bool, BoardKey?>((
  ref,
  board,
) {
  if (ref.watch(boardEditingProvider)) return true;
  return ref.watch(
        moveModeProvider.select(
          (s) => s is MoveModeActive && s.boardKey == board,
        ),
      ) ||
      ref.watch(
        resizeModeProvider.select(
          (s) => s is ResizeModeActive && s.boardKey == board,
        ),
      );
});
