/// The pin layer of the board canvas: one placement rendered as a live
/// [Pin], wired to the drag sources, the drop-target highlight, the
/// drag autoscroll, and the SE-corner resize handle.
library;

import 'package:upeg/src/widgets/expanded_modal/localized_fields.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/features/host_attach/host_attach_config_provider.dart';
import 'package:upeg/src/features/host_attach/host_attach_dispatch_provider.dart';
import 'package:upeg/src/features/memos/memo_pin_body.dart';
import 'package:upeg/src/features/memos/memo_roles.dart';
import 'package:upeg/src/features/toolkits/toolkit_loader_contract.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/pegboard_units.dart';
import 'package:upeg/src/rust/api/capability.dart';
import 'package:upeg/src/rust/api/pegboard.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/pin_provider.dart' show PinKey;
import 'package:upeg/src/state/capability_provider.dart';
import 'package:upeg/src/state/embed_resolver_provider.dart';
import 'package:upeg/src/state/external_readiness_provider.dart';
import 'package:upeg/src/state/focused_pin_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/state/live_outcome_provider.dart';
import 'package:upeg/src/state/running_tools_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/tool_roles.dart';
import 'package:upeg/src/widgets/board_canvas/board_grid_metrics.dart';
import 'package:upeg/src/widgets/board_canvas/drop_targets.dart';
import 'package:upeg/src/widgets/board_canvas/pin_drag.dart';
import 'package:upeg/src/widgets/board_canvas/resize_affordance.dart';
import 'package:upeg/src/widgets/controlled_embed/tile.dart';
import 'package:upeg/src/widgets/expanded_modal/external_readiness_panel.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';
import 'package:upeg/src/widgets/expanded_modal/webview_panel.dart';
import 'package:upeg/src/widgets/host_attach_notice_body.dart';
import 'package:upeg/src/widgets/inline/generic_inline_pin_body.dart';
import 'package:upeg/src/widgets/pin.dart';
import 'package:upeg/src/widgets/pin_save_status.dart';
import 'package:upeg/src/widgets/pin/pin_move_handle.dart';
import 'package:upeg/src/widgets/provider_not_configured_body.dart';
import 'package:upeg/src/widgets/surface_unsupported_body.dart';

/// Threshold in logical pixels from the top/bottom edge of the vertical
/// scroll viewport at which drag autoscroll activates.
const double _dragAutoscrollEdgeThreshold = 80.0;

/// Base scroll offset applied when the pointer is inside the autoscroll
/// edge zone.
const double _dragAutoscrollBaseDelta = 20.0;

/// Rows ahead of the pointer during a continuous drag that the grid
/// should expand to. Makes expansion **pointer-leading** so the user
/// never has to "step back, expand, step back, expand" — the drop
/// targets exist before the pointer arrives.
const int _dragExpansionLookaheadRows = 6;

/// Opacity applied to the translucent drag-feedback copy of a pin.
const double _dragFeedbackOpacity = 0.75;

/// Catalog key shared with the Inline pin's failure line (copy lives in the
/// Rust En/Ko catalog), and the line cap that keeps it inside a small pin.
const String _liveFailureCopyKey = 'inline.dispatch_failed';
const int _liveFailureMaxLines = 3;

/// Provides keyboard actions for the pin selected by the board grid.
class BoardPinFocusNode extends FocusNode {
  BoardPinFocusNode(this.pinId, this.toolId) : super(skipTraversal: true);

  final PinId pinId;
  final ToolId toolId;
  VoidCallback? showContextMenu;

  bool enterEmbedBody() {
    for (final scope in descendants) {
      if (scope.debugLabel != EmbedBodyFocusScope.debugLabel) continue;
      for (final target in scope.descendants) {
        if (target.canRequestFocus) {
          target.requestFocus();
          return true;
        }
      }
    }
    return false;
  }
}

/// Wraps [Pin] with a Riverpod lookup for the tool label AND the modeless
/// drag affordance.
///
/// Modeless contract: the move handle is ALWAYS shown and a pin is ALWAYS
/// draggable. Two drag surfaces exist so the embed body keeps its pointer
/// events:
///   * plain pins (text body): the WHOLE surface is the drag source — a
///     tap still runs the tool because tap and the immediate drag
///     recognizer resolve in the gesture arena,
///   * gesture-owning bodies (embed / controlled-embed / memo): drag
///     originates ONLY from the injected move handle so the live body
///     (webview / text field) keeps receiving taps/scrolls untouched.
class PinWithLabel extends ConsumerStatefulWidget {
  static bool hasMountedEditor(ScrollController viewport, PinKey pin) =>
      _PinnedEditorKey(viewport, pin).currentContext != null;

  const PinWithLabel({
    required this.placement,
    required this.boardKey,
    required this.columns,
    required this.onTap,
    required this.gridKey,
    required this.onDragFinished,
    this.onEditColor,
    this.onOpenModal,
    this.onDragRowUpdate,
    this.onDragStarted,
    this.highlightKey,
    this.verticalScrollController,
    this.cellWidth = BoardGridMetrics.cellWidth,
    this.compact = false,
    this.enableArrangement = true,
    this.dragging = false,
    super.key,
  });

  final PlacementDto placement;
  final BoardKey boardKey;

  /// Board column count — bounds the drop-target highlight so it never
  /// renders for a pointer that has wandered past the last column.
  final int columns;
  final double cellWidth;

  final PinTapCallback onTap;
  final PinTapCallback? onEditColor;
  final PinTapCallback? onOpenModal;
  final GlobalKey gridKey;
  final VoidCallback onDragFinished;
  final VoidCallback? onDragStarted;

  /// Called on each pointer move during drag. Receives the computed grid
  /// row under the dragged pointer so the parent can trigger dynamic
  /// expansion.
  final ValueChanged<int>? onDragRowUpdate;

  /// Imperative handle onto the drop-target highlight layer. Updated
  /// DIRECTLY from `_onDragUpdate` (sharing its dispatch with
  /// [onDragRowUpdate] deliberately — see `DropHighlightLayer`'s class
  /// doc) instead of via a lifted-up callback, so a hover-only update
  /// never rebuilds anything outside that one small widget.
  final GlobalKey<DropHighlightLayerState>? highlightKey;

  /// Scroll controller for the vertical scroll view. When provided and
  /// the drag pointer approaches the viewport edge, autoscroll is triggered
  /// so newly-expanded drop targets become reachable without lifting.
  final ScrollController? verticalScrollController;

  /// Mobile/list presentation. Compact pins keep the same live body, tap
  /// routing, modal affordance, output rendering, and semantics as the
  /// desktop pin, but deliberately do not expose desktop-only move/resize
  /// gestures. The persisted placement is still passed through unchanged.
  final bool compact;
  final bool enableArrangement;
  final bool dragging;

  @override
  ConsumerState<PinWithLabel> createState() => _PinWithLabelState();
}

/// The grid and reading views share a vertical viewport controller. Keep
/// a mounted editor attached to its pin while the surrounding tree changes.
final class _PinnedEditorKey extends GlobalKey {
  const _PinnedEditorKey(this.viewport, this.pin) : super.constructor();

  final Object viewport;
  final PinKey pin;

  @override
  bool operator ==(Object other) =>
      other is _PinnedEditorKey &&
      identical(viewport, other.viewport) &&
      pin == other.pin;
  @override
  int get hashCode => Object.hash(identityHashCode(viewport), pin);
}

class _PinWithLabelState extends ConsumerState<PinWithLabel> {
  late final _focusNode = BoardPinFocusNode(
    PinId.parse(widget.placement.pinId),
    ToolId.parse(widget.placement.toolId),
  );

  bool _hovered = false;

  PlacementDto get placement => widget.placement;
  BoardKey get boardKey => widget.boardKey;
  int get columns => widget.columns;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final toolId = ToolId.parse(placement.toolId);
    final pinKey = (boardKey, PinId.parse(placement.pinId));
    final ToolDto? tool = ref.watch(toolByIdProvider(toolId));
    final readinessTarget = tool?.invoker == InvokerDto.external_
        ? readinessTargetFor(tool!, boardKey: boardKey)
        : null;
    final readinessInspection = readinessTarget == null
        ? null
        : ref.watch(externalReadinessProvider(readinessTarget));
    final focused = ref.watch(focusedPinProvider) == pinKey.$2;
    final canArrange = widget.enableArrangement && !widget.compact;
    final editing = canArrange && ref.watch(boardEditingProvider);
    final showResize = editing || focused || _hovered;
    // Zero-input Inline/Function tools are candidates too: `GenericInlinePinBody`
    // renders a bare Run affordance when a tool declares no input fields, so
    // the input-field count no longer gates eligibility for the inline body.
    final genericInlineCandidate =
        tool != null &&
        tool.pinKind == PinKindDto.inline &&
        tool.invoker == InvokerDto.function;
    final genericInlineBodyEligible =
        genericInlineCandidate &&
        (!ref.watch(isWasmRuntimeProvider) ||
            ref.read(toolCapabilityFnProvider)(toolId.value)
                is! DispatchCapabilityDto_Unsupported);

    // Live polling: Timer pins without an input-aware inline contract watch
    // liveOutcomeProvider and feed structured outcome values into the Pin
    // body. Input-aware candidates never use that empty-args poller, even
    // when this runtime cannot render their form. Non-Timer sources feed the
    // last user-driven dispatch outcome (inline-first activation, issue 7).
    CanonicalToolResult? outputResult;
    var stale = false;
    LiveOutcomeFailed? liveFailure;
    DateTime? restoredAt;
    var outputTruncated = false;
    if (tool != null &&
        tool.source is SourceDto_Timer &&
        !genericInlineCandidate) {
      final liveState = ref.watch(
        liveOutcomeProvider((pinKey: pinKey, toolId: toolId)),
      );
      switch (liveState) {
        case LiveOutcomeFresh(:final outcome):
          outputResult = outcome;
        case LiveOutcomeStale(:final lastOutcome):
          outputResult = lastOutcome;
          stale = true;
        case LiveOutcomePending():
          break;
        case final LiveOutcomeFailed failure:
          liveFailure = failure;
      }
    } else if (tool != null) {
      // Inline rendering keeps its ok-only contract; restored entries
      // additionally carry their recording timestamp so the pin shows
      // the "result saved · N ago" badge instead of passing off a previous
      // session's result as fresh.
      final last = ref.watch(pinLastOutcomeProvider(pinKey));
      if (last != null && last.result.ok) {
        outputResult = last.result;
        if (last case RestoredOutcome(:final updatedAt, :final truncated)) {
          restoredAt = updatedAt;
          outputTruncated = truncated;
        }
      }
    }

    // Inline bodyOverride pins: replace the text body with a widget that
    // IS the tool. `bodyOwnsGesture` is true when that widget must own
    // the pointer (embed webviews, the memo text field) so tap-to-modal
    // is disabled; it stays false for the passive "needs setup" state, which
    // keeps the tap so the user still gets the clear message.
    //
    // Modeless: the live body is ALWAYS rendered — there is no edit-mode
    // static-chip fallback anymore.
    Widget? bodyOverride;
    var bodyOwnsGesture = false;
    // The generic inline body wants a split gesture: its input controls
    // capture their own taps (inline editing), and a tap anywhere else on
    // the pin opens the expanded modal. `deferToChild` (Pin) routes that
    // for us — so this pin keeps a live tap handler that opens the modal.
    var inlineTapOpensModal = false;
    if (tool != null) {
      if (readinessInspection case AsyncLoading()) {
        bodyOverride = const ExternalReadinessStatusBadge(
          labelKey: 'readiness.checking',
        );
        bodyOwnsGesture = true;
      } else if (readinessInspection case AsyncError(:final error)) {
        bodyOverride = ExternalReadinessStatusBadge(
          labelKey: externalReadinessErrorKey(error),
          onRecheck: () => recheckExternalReadiness(ref, readinessTarget!),
        );
        bodyOwnsGesture = true;
      } else if (readinessInspection case AsyncData(
        value: ExternalReadinessInspected(blocksRun: true),
      )) {
        bodyOverride = ExternalReadinessBadge(
          tool: tool,
          target: readinessTarget!,
        );
        bodyOwnsGesture = true;
      } else if (isMemoNotepadTool(tool)) {
        // memo.scratch: an always-live inline notepad backed by the
        // memos store. No activation step — the text field is the tool.
        bodyOverride = MemoPinBody(pinKey: pinKey);
        bodyOwnsGesture = true;
      } else if (toolNeedsProviderConfig(tool)) {
        // eth.gas-style: live external data, no configured provider.
        // The manifest-level credential name (when the loader registered
        // one) makes the copyable fix-it command concrete.
        bodyOverride = ProviderNotConfiguredBody(
          credentialName: tool.credentialName,
        );
      } else if (tool.pinKind == PinKindDto.embed ||
          tool.pinKind == PinKindDto.controlledEmbed) {
        // Both Passive Embed (naked WebView) and Controlled Embed (form +
        // WebView + Run + outputs) use the same slot; the live UI owns
        // the gesture surface.
        final resolveEmbed = ref.read(resolveEmbedFnProvider);
        final resolution = resolveEmbed(toolId: toolId, args: ToolArgs.empty);
        if (resolution != null) {
          final editorKey = _PinnedEditorKey(
            widget.verticalScrollController ?? widget.gridKey,
            pinKey,
          );
          bodyOverride = switch (tool.pinKind) {
            PinKindDto.embed => WebViewPanel(
              key: editorKey,
              resolution: resolution,
              transformToolsEmbed: tool.id == 'embed.transform_tools',
              boardTile: true,
              deferWebLoad:
                  boardKey.value == 'dev' && tool.id == 'embed.transform_tools',
              userAgent: kMobileUserAgent,
            ),
            PinKindDto.controlledEmbed => ControlledEmbedTile(
              key: editorKey,
              tool: tool,
              resolution: resolution,
              pinKey: pinKey,
              // ControlledEmbed uses the same canonical output display rows
              // as normal pins; pass the board tool schema explicitly so
              // selector output ids resolve to user-facing labels inline.
              outputFields: localizedOutputFields(ref, tool, tool.outputFields),
            ),
            _ => null,
          };
          bodyOwnsGesture = bodyOverride != null;
        }
      } else if (genericInlineBodyEligible) {
        // Generic inline body: an Inline-kind in-process function renders
        // its form + live result directly on the tile. The form adapts to
        // the tool's input signature (any field count/type, zero included:
        // no fields means a bare Run affordance) — no per-tool template.
        // Gated off for wasm-unsupported tools so the
        // honest capability notice / attach routing below still applies.
        bodyOverride = GenericInlinePinBody(
          tool: tool,
          pinKey: pinKey,
          compactBoard: widget.compact,
        );
        bodyOwnsGesture = true;
        inlineTapOpensModal = true;
      }
    }

    // Honest surface capability (Rust decides once, surfaces obey): on the
    // wasm/PWA runtime some invokers (external/http/chain/llm/wasm) and
    // native-only Function tools physically cannot dispatch in-process.
    // Native surfaces support everything, so this is gated on the wasm
    // runtime and only applies to plain runnable pins (memo/embed/provider
    // bodies keep their own specialized rendering).
    //
    // When such a tool is attach-solvable AND a host is paired (Task B3),
    // route the pin through the daemon instead of showing only a notice:
    // tapping dispatches remotely and the canonical result renders inline
    // via `lastOutcomeProvider`, exactly like an in-process run. When no
    // host is paired (or the reason is native-only) fall back to the honest
    // "unsupported" notice, with a pairing nudge for attach-solvable reasons.
    var attachRouted = false;
    if (tool != null &&
        bodyOverride == null &&
        ref.watch(isWasmRuntimeProvider)) {
      final capability = ref.read(toolCapabilityFnProvider)(toolId.value);
      if (capability is DispatchCapabilityDto_Unsupported) {
        final reason = capability.reason;
        final attachable = hostAttachCanSolve(reason);
        final configured = ref.watch(hostAttachConfigProvider).isConfigured;
        if (attachable && configured) {
          attachRouted = true;
          final notice = hostAttachNoticeFor(
            ref.watch(pinAttachResultProvider(pinKey)),
          );
          if (notice != null) {
            // A failed remote attempt: show the honest attach notice. The
            // pin stays tappable so the user can retry after fixing the
            // token / re-enabling the daemon's REST API.
            bodyOverride = HostAttachNoticeBody(notice: notice);
            bodyOwnsGesture = false;
          }
          // ok / not-yet-dispatched: keep the plain runnable body; the ok
          // result (recorded into lastOutcomeProvider) renders as output.
        } else {
          bodyOverride = SurfaceUnsupportedBody(
            reason: reason,
            showAttachHint: attachable,
          );
          bodyOwnsGesture = false;
        }
      }
    }

    // A Live pin that has never succeeded shows the same safe failure line as
    // an Inline pin instead of looking idle. Every specialised body above
    // wins; this one stays a plain tap-to-run pin (no gesture ownership).
    final showsLiveFailure = bodyOverride == null && liveFailure != null;
    if (showsLiveFailure) {
      bodyOverride = _LiveFailureBody(errorCode: liveFailure.errorCode);
    }

    // Gesture-owning bodyOverride pins don't activate on tap — the inline
    // widget owns the gesture surface. Attach-routed pins tap to dispatch
    // remotely; everyone else keeps the host-supplied tap = run.
    final PinTapCallback? tapHandler;
    if (inlineTapOpensModal) {
      // Tap outside the inline input controls opens the expanded modal
      // (seeded with the inline draft); taps on the fields edit in place.
      tapHandler = widget.onOpenModal;
    } else if (bodyOwnsGesture) {
      tapHandler = null;
    } else if (attachRouted) {
      tapHandler = (_) => unawaited(
        ref
            .read(hostAttachDispatchProvider.notifier)
            .run(toolId, ToolArgs.empty, pinKey: pinKey),
      );
    } else {
      tapHandler = widget.onTap;
    }
    final payload = PinDragPayload(pinKey: pinKey, toolId: toolId);

    final label = tool == null
        ? null
        : toolMetadata(ref, tool, key: 'label', fallback: tool.label);
    final description = tool == null
        ? null
        : toolMetadata(
            ref,
            tool,
            key: 'description',
            fallback: tool.description,
          );
    final kind = tool == null ? null : UpegPinKind.fromDto(tool.pinKind);
    final outputFields = tool == null
        ? const <OutputFieldDto>[]
        : localizedOutputFields(ref, tool, tool.outputFields);

    // A cheap, text-body copy of the pin used as the translucent drag
    // feedback. Built without the live body so an embed pin never mounts a
    // second webview while dragging.
    final feedbackPin = Pin(
      placement: placement,
      toolLabel: label,
      toolDescription: description,
      toolkit: tool?.toolkit,
      pinKind: kind,
      outputFields: outputFields,
      outputResult: outputResult,
      restoredAt: restoredAt,
      outputTruncated: outputTruncated,
      stale: stale,
      focused: focused,
      showMoveHandle: canArrange,
      reserveMountSpace: !widget.compact,
      allowResize: canArrange,
      pinColorOverride: placement.color,
    );

    final pin = Pin(
      placement: placement,
      toolLabel: label,
      toolDescription: description,
      toolkit: tool?.toolkit,
      pinKind: kind,
      outputFields: outputFields,
      outputResult: outputResult,
      restoredAt: restoredAt,
      outputTruncated: outputTruncated,
      stale: stale,
      running: ref.watch(pinIsRunningProvider(pinKey)),
      focused: focused,
      showMoveHandle: canArrange,
      reserveMountSpace: !widget.compact,
      allowResize: canArrange,
      fixedMount: !canArrange,
      // Gesture-owning bodies drag only from the injected handle; the pin
      // surface itself stays a plain click target so the webview/text
      // field keeps its pointer events.
      moveHandle: canArrange && bodyOwnsGesture
          ? _buildDragHandle(
              payload,
              feedbackPin,
              tokens,
              face: tokens
                  .forTool(tool?.toolkit ?? '', placement.toolId)
                  .surface,
              active: showResize,
            )
          : null,
      cursor: !canArrange
          ? SystemMouseCursors.click
          : bodyOwnsGesture
          ? SystemMouseCursors.click
          : SystemMouseCursors.grab,
      pinColorOverride: placement.color,
      onTap: tapHandler,
      tapHintKey: inlineTapOpensModal
          ? 'a11y.pin.hint_open'
          : 'a11y.pin.hint_run',
      onEditColor: widget.onEditColor,
      onOpenModal: widget.onOpenModal,
      bodyOverride: bodyOverride,
      // The failure line is the pin's only status (there is no result for
      // the Semantics value), so assistive technology must reach its text.
      exposeBodySemantics: bodyOwnsGesture || showsLiveFailure,
    );

    final Widget interactive;
    if (!canArrange) {
      // Reading modes leave all pointer events to the live card.
      interactive = pin;
    } else if (bodyOwnsGesture) {
      // Lift the tool off its old socket without disposing the editor or
      // mounting another web view.
      interactive = IgnorePointer(
        ignoring: widget.dragging,
        child: Opacity(opacity: widget.dragging ? 0 : 1, child: pin),
      );
    } else {
      // Plain pin: the whole surface is the drag source.
      interactive = Draggable<PinDragPayload>(
        data: payload,
        // Capture the tool id BEFORE handing the payload off so an async
        // commit later cannot race a UI-driven state reset (see
        // feedback_dragend_race.md — the retired Dioxus surface hit the
        // same race).
        onDragStarted: widget.onDragStarted,
        onDragCompleted: widget.onDragFinished,
        onDraggableCanceled: (_, _) => widget.onDragFinished(),
        onDragUpdate: _onDragUpdate,
        feedback: _dragFeedback(feedbackPin),
        // Leave the source slot visible beneath the drag feedback.
        childWhenDragging: const SizedBox.expand(),
        child: pin,
      );
    }

    // SE-corner resize handle — always visible (same modeless policy as
    // the move handle) and stacked ABOVE the pin surface so it keeps
    // its pointer events even when the body owns gestures (embed
    // webview / memo field).
    final manifest =
        tool?.pegboardUnits.footprint ?? (cols: placement.w, rows: placement.h);
    void focusThisPin() {
      if (ref.read(focusedPinProvider) == pinKey.$2) return;
      ref.read(focusedPinProvider.notifier).focus(pinKey.$2);
    }

    _focusNode.showContextMenu = () {
      final box = context.findRenderObject() as RenderBox;
      unawaited(
        pin.showContextMenu(
          context,
          ref,
          box.localToGlobal(Offset(0, box.size.height)),
        ),
      );
    };
    final focusedPin = Focus(
      focusNode: _focusNode,
      skipTraversal: true,
      includeSemantics: false,
      // The grid owns a single Tab stop. A pin's controls join traversal
      // while the user is interacting with that pin.
      descendantsAreTraversable: _focusNode.hasFocus,
      onFocusChange: (hasFocus) {
        if (hasFocus) focusThisPin();
        setState(() {});
      },
      child: Listener(
        onPointerDown: (_) => focusThisPin(),
        child: Stack(
          clipBehavior: Clip.none,
          // `expand` sizes the non-positioned pin surface to the slot
          // WITHOUT an extra `Positioned` wrapper, so existing
          // "grid Positioned is the Pin's ancestor" contracts stay intact.
          fit: StackFit.expand,
          children: [
            interactive,
            if (tool != null && !genericInlineBodyEligible && !bodyOwnsGesture)
              Positioned(
                left: 4,
                right: 18,
                bottom: 4,
                child: PinSaveStatus(
                  pinKey: pinKey,
                  toolId: toolId,
                  compact: true,
                ),
              ),
            if (canArrange && !widget.dragging)
              Positioned(
                right: resizeHandleInset,
                bottom: resizeHandleInset,
                child: Opacity(
                  opacity: showResize ? 1 : 0,
                  child: ResizeHandle(
                    placement: placement,
                    boardKey: boardKey,
                    maxCols: columns,
                    cellWidth: widget.cellWidth,
                    manifestCols: manifest.cols,
                    manifestRows: manifest.rows,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (!canArrange) return focusedPin;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: focusedPin,
    );
  }

  /// Draggable move handle for gesture-owning (embed/memo) pins: dragging
  /// this small icon moves the pin while the live body underneath keeps
  /// every pointer event.
  Widget _buildDragHandle(
    PinDragPayload payload,
    Widget feedbackPin,
    UpegTokens tokens, {
    required Color face,
    required bool active,
  }) {
    return Draggable<PinDragPayload>(
      data: payload,
      // The source is only the handle, while feedback spans the whole pin.
      // Anchor the feedback to the pointer's position within that pin.
      dragAnchorStrategy: (draggable, dragContext, position) {
        final pinBox = context.findRenderObject() as RenderBox;
        return pinBox.globalToLocal(position);
      },
      onDragStarted: widget.onDragStarted,
      onDragCompleted: widget.onDragFinished,
      onDraggableCanceled: (_, _) => widget.onDragFinished(),
      onDragUpdate: _onDragUpdate,
      feedback: _dragFeedback(feedbackPin),
      child: PinMoveHandle(
        tokens: tokens,
        capColor: parsePinColor(placement.color),
        face: face,
        active: active,
      ),
    );
  }

  /// Sized, translucent copy of the pin used as drag feedback. The overlay
  /// sits inside an unconstrained Theater so the feedback widget must
  /// provide its own finite size (Pin chrome uses Expanded inside Column).
  Widget _dragFeedback(Widget child) {
    return Material(
      key: const Key('board-canvas-drag-feedback'),
      color: Colors.transparent,
      child: SizedBox(
        width: BoardGridMetrics.pixelW(placement.w, width: widget.cellWidth),
        height: BoardGridMetrics.pixelH(placement.h) + PegMountMetrics.inset,
        child: Opacity(opacity: _dragFeedbackOpacity, child: child),
      ),
    );
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final RenderBox? box =
        widget.gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    // Use full global position for correct local offset (not
    // Offset(0, dy) which produces wrong results when the grid
    // is not aligned to the screen origin).
    final local = box.globalToLocal(details.globalPosition);
    final localX = local.dx;
    final localY = local.dy - PegMountMetrics.inset;
    final cellH = BoardGridMetrics.cellHeight;
    final gap = BoardGridMetrics.gap;
    final rowSize = cellH + gap;
    final colSize = widget.cellWidth + gap;
    final pointerRow = ((localY + gap / 2) / rowSize).floor();
    final pointerCol = ((localX + gap / 2) / colSize).floor();
    // Expand pointer-leading: request rows ahead of the cursor so
    // drop targets exist before the pointer arrives, eliminating
    // the "step back, expand, step back, expand" pattern.
    widget.onDragRowUpdate?.call(pointerRow + _dragExpansionLookaheadRows);

    // Drop-target hover highlight: the ACTUAL cell under the pointer
    // (no lookahead — a drop commits where the pointer IS, not where
    // it's headed). Shares this dispatch with the row-expansion call
    // above rather than a second DragTarget-driven one; updates the
    // highlight layer's OWN state directly (see `DropHighlightLayer`'s
    // class doc for why that isolation matters here).
    if (pointerCol >= 0 && pointerCol < columns && pointerRow >= 0) {
      widget.highlightKey?.currentState?.updateHover(
        pointerCol,
        pointerRow,
        PinDragPayload(
          pinKey: (boardKey, PinId.parse(placement.pinId)),
          toolId: ToolId.parse(placement.toolId),
        ),
      );
    } else {
      widget.highlightKey?.currentState?.clearHover();
    }

    // Autoscroll when the drag pointer approaches either vertical
    // viewport edge. Downward scrolling makes newly-expanded rows
    // reachable; upward scrolling keeps existing rows above reachable.
    final ctrl = widget.verticalScrollController;
    if (ctrl != null && ctrl.hasClients) {
      // Use the scroll position's viewportDimension for the visible area.
      final viewportHeight = ctrl.position.viewportDimension;
      // localY is in the content coordinate system. Convert to viewport
      // coordinates by subtracting the current scroll offset.
      final pointerInViewport = localY - ctrl.offset;
      final pointerInView = pointerInViewport
          .clamp(0.0, viewportHeight)
          .toDouble();
      final distanceFromTop = pointerInView;
      final distanceFromBottom = viewportHeight - pointerInView;
      final maxExtent = ctrl.position.maxScrollExtent;
      if (maxExtent <= 0) return;

      if (distanceFromTop < _dragAutoscrollEdgeThreshold) {
        final progress = 1.0 - (distanceFromTop / _dragAutoscrollEdgeThreshold);
        final delta =
            _dragAutoscrollBaseDelta + progress * _dragAutoscrollBaseDelta;
        final targetOffset = (ctrl.offset - delta).clamp(0.0, maxExtent);
        if (targetOffset == ctrl.offset) return;
        ctrl.jumpTo(targetOffset);
      } else if (distanceFromBottom < _dragAutoscrollEdgeThreshold) {
        final progress =
            1.0 - (distanceFromBottom / _dragAutoscrollEdgeThreshold);
        final delta =
            _dragAutoscrollBaseDelta + progress * _dragAutoscrollBaseDelta;
        final targetOffset = (ctrl.offset + delta).clamp(0.0, maxExtent);
        if (targetOffset == ctrl.offset) return;
        ctrl.jumpTo(targetOffset);
      }
    }
  }
}

/// Body of a Live pin whose polling has failed without ever succeeding.
///
/// Known toolkit error codes select localized copy beside the tool label.
class _LiveFailureBody extends ConsumerWidget {
  const _LiveFailureBody({this.errorCode});

  final String? errorCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    return Padding(
      padding: UpegSizing.pinBodyPadding,
      child: Text(
        t(
          ref,
          ToolkitFailureKind.messageKeyForCanonicalCode(errorCode) ??
              _liveFailureCopyKey,
        ),
        maxLines: _liveFailureMaxLines,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          fontFamily: upegMonoFontFamily,
          fontFamilyFallback: upegMonoFontFamilyFallback,
          color: tokens.warn,
        ),
      ),
    );
  }
}
