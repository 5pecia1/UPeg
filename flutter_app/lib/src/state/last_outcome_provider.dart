/// Saved dispatch outcomes per board placement, including live polling.
///
/// Inline-first activation (issue 7): when a runnable pin with no
/// required inputs is activated (`PinActivationDto.dispatchImmediate`),
/// the board fires the dispatch and records the canonical result here.
/// The board-canvas Pin body reads it back and renders the result inline,
/// so a single tap runs the tool and shows its answer in place — no
/// modal, no snackbar-only result.
///
/// Persistence: accepted outcomes are stored per `(board, pin)` in native
/// SQLite or browser storage. Failed writes remain visible as [FreshOutcome]
/// with `persisted = false` and can be retried. Results are loaded lazily per
/// pin; native reads and writes run asynchronously, while browser storage uses
/// the synchronous web bridge. A fresh result wins over a late restored result.
/// Restored entries carry their original recording timestamp, and persisted
/// off-board results are evicted from memory and loaded again when needed.
///
/// SoC: this provider owns only the outcome cache keyed by [PinKey].
/// `liveOutcomeProvider` owns Timer-source polling and records successful
/// polls here alongside user-driven (tap / Enter / palette) results.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, immutable, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:upeg/src/identity.dart';
import 'package:upeg/src/rust/api/last_outcomes.dart'
    as frb
    show
        loadLastOutcome,
        loadLastOutcomeAsync,
        recordLastOutcome,
        recordLastOutcomeAsync;
import 'package:upeg/src/rust/api/last_outcomes.dart' show LastOutcomeDto;
import 'package:upeg/src/rust/api/tools.dart' show CanonicalToolResult;
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/state/current_board_provider.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';

/// One cached dispatch outcome, tagged with how it got here.
@immutable
sealed class PinOutcome {
  const PinOutcome({required this.result, this.args});

  /// The canonical dispatch result to render.
  final CanonicalToolResult result;

  /// Inputs captured when this result ran, never the currently edited draft.
  final ToolArgs? args;
}

/// An outcome produced by a dispatch in this session.
final class FreshOutcome extends PinOutcome {
  const FreshOutcome({
    required super.result,
    super.args,
    this.persisted = true,
  });

  /// Null means persistence was intentionally skipped for this outcome.
  final bool? persisted;
}

/// An outcome hydrated from the persisted last-outcome store — the tool
/// has not run in this session; [updatedAt] is when its row was saved.
final class RestoredOutcome extends PinOutcome {
  const RestoredOutcome({
    required super.result,
    super.args,
    required this.updatedAt,
    required this.truncated,
  });

  /// When the restored result was originally recorded.
  final DateTime updatedAt;

  /// `true` for a legacy row shortened by the former store size cap.
  /// New writes retain complete outputs; restored partial previews stay marked.
  final bool truncated;
}

/// FRB write-through seam — swap in tests to observe/replace persistence.
typedef LastOutcomePersist =
    FutureOr<void> Function({
      required String boardKey,
      required String pinId,
      required String toolId,
      required CanonicalToolResult result,
      String? argsJson,
    });

/// FRB hydration seam — swap in tests to feed persisted rows.
typedef LastOutcomeLoad =
    FutureOr<LastOutcomeDto?> Function(String boardKey, String pinId);

final lastOutcomePersistProvider = Provider<LastOutcomePersist>(
  (ref) =>
      ({
        required boardKey,
        required pinId,
        required toolId,
        required result,
        argsJson,
      }) => (kIsWeb ? frb.recordLastOutcome : frb.recordLastOutcomeAsync)(
        boardKey: boardKey,
        pinId: pinId,
        toolId: toolId,
        result: result,
        argsJson: argsJson,
      ),
);

final lastOutcomeLoadProvider = Provider<LastOutcomeLoad>(
  (ref) =>
      (boardKey, pinId) => kIsWeb
      ? frb.loadLastOutcome(boardKey: boardKey, pinId: pinId)
      : frb.loadLastOutcomeAsync(boardKey: boardKey, pinId: pinId),
);

/// Central map of placement identity → most recent user-driven outcome.
final lastOutcomeProvider =
    NotifierProvider<LastOutcomeNotifier, Map<PinKey, PinOutcome>>(
      LastOutcomeNotifier.new,
    );

/// Convenience selector: the last recorded outcome for [pinKey], or
/// `null` when the tool has not been dispatched in this session and no
/// persisted result was restored. Lets a single Pin watch only its own
/// slot instead of the whole map.
final pinLastOutcomeProvider = Provider.autoDispose.family<PinOutcome?, PinKey>(
  (ref, pinKey) {
    final outcome = ref.watch(
      lastOutcomeProvider.select((values) => values[pinKey]),
    );
    final notifier = ref.read(lastOutcomeProvider.notifier);
    scheduleMicrotask(() {
      if (ref.mounted) notifier.ensurePinHydrated(pinKey);
    });
    return outcome;
  },
);

class PinOutcomeLoadFailure extends Notifier<bool> {
  PinOutcomeLoadFailure(this.pinKey);
  final PinKey pinKey;
  @override
  bool build() =>
      ref.read(lastOutcomeProvider.notifier).hasPinLoadFailure(pinKey);
  void setFailed(bool failed) => state = failed;
}

final pinOutcomeLoadFailureProvider = NotifierProvider.autoDispose
    .family<PinOutcomeLoadFailure, bool, PinKey>(PinOutcomeLoadFailure.new);

class LastOutcomeNotifier extends Notifier<Map<PinKey, PinOutcome>> {
  final _runs = <PinKey, int>{};
  final _loaded = <PinKey>{};
  final _inactiveBoards = <BoardKey>{};
  final _loading = <PinKey, Object>{};
  final _loadFailures = <PinKey>{};
  final _writes = <PinKey, Future<void>>{};
  final _pendingWrites =
      <
        PinKey,
        ({
          ToolId tool,
          CanonicalToolResult result,
          ToolArgs? args,
          FreshOutcome fresh,
        })
      >{};
  int _nextRun = 0;
  int _generation = 0;
  final _deferredRuns =
      <
        PinKey,
        ({ToolId tool, CanonicalToolResult result, ToolArgs? args, int token})
      >{};
  bool _contextChanging = false;
  int _contextEpoch = 0;
  int get contextEpoch => _contextEpoch;
  bool get contextChanging => _contextChanging;

  void beginContextChange() {
    _contextEpoch++;
    _contextChanging = true;
  }

  void endContextChange({required bool committed}) {
    _contextChanging = false;
    final pending = Map.of(_deferredRuns);
    _deferredRuns.clear();
    if (committed) {
      _runs.clear();
      return;
    }
    for (final entry in pending.entries) {
      final value = entry.value;
      record(
        entry.key,
        value.tool,
        value.result,
        args: value.args,
        runToken: value.token,
      );
    }
  }

  int beginRun(PinKey pinKey) {
    final token = ++_nextRun;
    _runs[pinKey] = token;
    return token;
  }

  bool isLatestRun(PinKey pinKey, int token) => _runs[pinKey] == token;
  bool hasPinLoadFailure(PinKey key) => _loadFailures.contains(key);
  bool hasLoadFailure(BoardKey board) =>
      _loadFailures.any((key) => key.$1 == board);

  void retryPinLoad(PinKey key) {
    _loadFailures.remove(key);
    ref.read(pinOutcomeLoadFailureProvider(key).notifier).setFailed(false);
    ensurePinHydrated(key);
  }

  // Hydration is initiated by the pin selector, so off-screen pins do not
  // deserialize their potentially large result bodies.
  void hydrateForBoard(BoardKey board) {
    final keys = {
      ..._loaded,
      ..._loadFailures,
    }.where((key) => key.$1 == board).toList();
    for (final key in keys) {
      _loaded.remove(key);
      _loadFailures.remove(key);
      ensurePinHydrated(key);
    }
  }

  void ensurePinHydrated(PinKey key) {
    if (_loaded.contains(key) ||
        _loading.containsKey(key) ||
        _loadFailures.contains(key) ||
        !ref.mounted) {
      return;
    }
    final request = Object();
    _loading[key] = request;
    final generation = _generation;
    Future<LastOutcomeDto?>.sync(
      () => ref.read(lastOutcomeLoadProvider)(key.$1.value, key.$2.value),
    ).then(
      (row) {
        if (!ref.mounted ||
            generation != _generation ||
            !identical(_loading[key], request)) {
          return;
        }
        _loading.remove(key);
        _loadFailures.remove(key);
        ref.read(pinOutcomeLoadFailureProvider(key).notifier).setFailed(false);
        _loaded.add(key);
        if (row != null &&
            row.toolId != fileMetadataToolId &&
            state[key] is! FreshOutcome) {
          state = {
            ...state,
            key: RestoredOutcome(
              result: row.result,
              args: row.argsJson == null
                  ? null
                  : ToolArgs.tryDecodeObject(row.argsJson!),
              updatedAt: DateTime.fromMillisecondsSinceEpoch(
                row.updatedAtMs.toInt(),
              ),
              truncated: row.truncated,
            ),
          };
        } else if (state[key] is RestoredOutcome) {
          state = {...state}..remove(key);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!ref.mounted ||
            generation != _generation ||
            !identical(_loading[key], request)) {
          return;
        }
        _loading.remove(key);
        _loadFailures.add(key);
        ref.read(pinOutcomeLoadFailureProvider(key).notifier).setFailed(true);
        debugPrint('upeg: loadLastOutcome failed: $error');
      },
    );
  }

  @override
  Map<PinKey, PinOutcome> build() {
    ref.listen<BoardKey?>(currentBoardKeyProvider, (previous, next) {
      if (next != null) _inactiveBoards.remove(next);
      if (previous == null || previous == next) return;
      _inactiveBoards.add(previous);
      final discard = state.entries
          .where(
            (entry) =>
                entry.key.$1 == previous &&
                (entry.value is RestoredOutcome ||
                    (entry.value is FreshOutcome &&
                        (entry.value as FreshOutcome).persisted == true)),
          )
          .map((entry) => entry.key)
          .toSet();
      _loaded.removeWhere((key) => key.$1 == previous);
      for (final key
          in _loadFailures.where((key) => key.$1 == previous).toList()) {
        _loadFailures.remove(key);
        ref.read(pinOutcomeLoadFailureProvider(key).notifier).setFailed(false);
      }
      _loading.removeWhere((key, _) => key.$1 == previous);
      if (discard.isNotEmpty) {
        state = {...state}..removeWhere((key, _) => discard.contains(key));
      }
    });
    ref.onDispose(() {
      _generation++;
    });
    return const {};
  }

  bool record(
    PinKey pinKey,
    ToolId toolId,
    CanonicalToolResult outcome, {
    ToolArgs? args,
    int? runToken,
  }) {
    if (!ref.mounted || (runToken != null && _runs[pinKey] != runToken)) {
      return false;
    }
    if (_contextChanging) {
      if (runToken != null) {
        _deferredRuns[pinKey] = (
          tool: toolId,
          result: outcome,
          args: args,
          token: runToken,
        );
      }
      return false;
    }
    final fresh = FreshOutcome(result: outcome, args: args, persisted: null);
    state = {...state, pinKey: fresh};
    if (toolId.value == fileMetadataToolId) return true;
    _pendingWrites[pinKey] = (
      tool: toolId,
      result: outcome,
      args: args,
      fresh: fresh,
    );
    _startWriting(pinKey, ref.read(lastOutcomePersistProvider));
    return true;
  }

  void _startWriting(PinKey pinKey, LastOutcomePersist persist) {
    if (_writes.containsKey(pinKey)) return;
    final completion = Completer<void>();
    final write = completion.future;
    _writes[pinKey] = write;
    Future<void>.sync(() async {
      while (_pendingWrites.containsKey(pinKey)) {
        final pending = _pendingWrites.remove(pinKey)!;
        try {
          await persist(
            boardKey: pinKey.$1.value,
            pinId: pinKey.$2.value,
            toolId: pending.tool.value,
            result: pending.result,
            argsJson: pending.args?.encodeJson(),
          );
          if (ref.mounted && identical(state[pinKey], pending.fresh)) {
            if (_inactiveBoards.contains(pinKey.$1)) {
              state = {...state}..remove(pinKey);
            } else {
              state = {
                ...state,
                pinKey: FreshOutcome(
                  result: pending.result,
                  args: pending.args,
                  persisted: true,
                ),
              };
            }
          }
        } on Object catch (error) {
          if (ref.mounted && identical(state[pinKey], pending.fresh)) {
            state = {
              ...state,
              pinKey: FreshOutcome(
                result: pending.result,
                args: pending.args,
                persisted: false,
              ),
            };
          }
          debugPrint('upeg: recordLastOutcome failed: $error');
        }
      }
    }).whenComplete(() {
      if (identical(_writes[pinKey], write)) {
        _writes.remove(pinKey);
        // A record can arrive after the loop finishes but before this callback.
        if (_pendingWrites.containsKey(pinKey)) _startWriting(pinKey, persist);
      }
      completion.complete();
    });
  }

  Future<void> flushAll() async {
    while (_writes.isNotEmpty) {
      await Future.wait(_writes.values.toList());
    }
    if (state.values.any(
      (value) => value is FreshOutcome && value.persisted == false,
    )) {
      throw StateError("Pending outcome persistence failed");
    }
  }

  Future<void> flushPin(PinKey key) async {
    while (_writes.containsKey(key)) {
      final pending = _writes[key];
      if (pending != null) await pending;
    }
  }

  Future<void> flushBoard(BoardKey board) async {
    while (_writes.keys.any((key) => key.$1 == board)) {
      await Future.wait(
        _writes.entries
            .where((entry) => entry.key.$1 == board)
            .map((entry) => entry.value)
            .toList(),
      );
    }
  }

  void retry(PinKey key, ToolId toolId) {
    final previous = state[key];
    if (previous != null) {
      record(key, toolId, previous.result, args: previous.args);
    }
  }

  void clear(PinKey key) {
    _runs.remove(key);
    _deferredRuns.remove(key);
    _loaded.remove(key);
    _loading.remove(key);
    _loadFailures.remove(key);
    ref.read(pinOutcomeLoadFailureProvider(key).notifier).setFailed(false);
    if (state.containsKey(key)) state = {...state}..remove(key);
  }

  void clearBoard(BoardKey board) {
    _runs.removeWhere((key, _) => key.$1 == board);
    _deferredRuns.removeWhere((key, _) => key.$1 == board);
    _loaded.removeWhere((key) => key.$1 == board);
    _loading.removeWhere((key, _) => key.$1 == board);
    _loadFailures.removeWhere((key) => key.$1 == board);
    state = {
      for (final entry in state.entries)
        if (entry.key.$1 != board) entry.key: entry.value,
    };
  }

  void resetMemory() {
    _generation++;
    _runs.clear();
    _inactiveBoards.clear();
    _loaded.clear();
    _loading.clear();
    _loadFailures.clear();
    state = const {};
  }
}
