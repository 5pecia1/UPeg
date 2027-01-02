part of '../../pages/expanded_modal_page.dart';

/// Render the modal shell; editing and dispatch state stay with the page.
Widget _buildModalFrame(_ExpandedModalPageState state, BuildContext context) {
  final ref = state.ref;
  final widget = state.widget;
  // Presentation actions resolve a statically declared target synchronously
  // on tap. Warm the cached catalogue while the form is visible so the
  // first action cannot observe the FutureProvider's loading frame.
  ref.watch(toolsProvider);
  final tokens = context.upeg;
  final touchActions = expandedModalUsesTouchActions(context);
  final tool = widget.tool;
  final toolkitState = ref.watch(
    toolkitRuntimeProvider.select((states) => states[tool.toolkit]),
  );
  final toolId = ToolId.parse(tool.id);
  final isEnglish = ref.watch(localeProvider) == LocaleDto.en;
  final webEntry = state.widget.webEntry;
  final description = webEntry != null && isEnglish
      ? webEntry.description
      : toolMetadata(
          ref,
          tool,
          key: 'description',
          fallback: webEntry?.description.isNotEmpty == true
              ? webEntry!.description
              : tool.description,
        );
  final bespoke = bespokeFor(toolId);
  final readinessAllowsRun = tool.invoker != InvokerDto.external_
      ? true
      : externalReadinessAllowsRun(
          ref.watch(
            externalReadinessProvider(
              readinessTargetFor(
                tool,
                boardKey: ref.watch(currentBoardKeyProvider),
              ),
            ),
          ),
        );
  final pin = state._editingPin;
  // Only a successful result for these inputs makes pinning the next step.
  final readyToPin =
      pin == null &&
      !state._phase.blocksRun &&
      !state._pinPending &&
      state._outcome?.ok == true &&
      state._outcomeInputRelation == ResultInputRelation.current;
  if (pin != null) {
    ref.listen(pinLastOutcomeProvider(pin), (_, next) {
      if (state._publishingOutcome || state._editingPin != pin) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (state._editingPin == pin) state._adoptOutcome(next);
      });
    });
  }
  final inputForm = Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (bespoke != null)
        KeyedSubtree(
          key: ValueKey(state._formRevision),
          child: bespoke(
            context,
            tool,
            state._handleBespokeSubmit,
            state._outcome?.primaryOutputText,
            state._bespokeInput,
            onInputChanged: state._handleBespokeInputChanged,
          ),
        )
      else ...[
        GenericFormWidget(
          key: ValueKey(state._formRevision),
          tool: tool,
          controller: state._controller,
          autofocus: true,
          boundInputKeys: widget.collapseBoundInputs
              ? widget.presentationAction?.bindings
                        .map((binding) => binding.target)
                        .toSet() ??
                    const {}
              : const {},
          onValidationChanged: state._handleFormValidation,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: ExpandedModalPrimaryButton(
            key: const Key('expanded-modal-run-btn'),
            label: t(ref, 'modal.action.run_short'),
            trailingHint: touchActions ? null : '[F1]',
            // Toolless tools (no required fields)
            // can always Run; otherwise gate on the
            // aggregate validation result. A request
            // in flight also disables Run so a slow
            // tool can't be double-fired.
            enabled:
                (tool.inputFields.isEmpty || state._formAllOk) &&
                readinessAllowsRun &&
                !state._phase.blocksRun &&
                !state._pinPending &&
                !state._draftLoadFailed,
            emphasized: !readyToPin,
            loading: state._phase.showsSpinner,
            onPressed: state._handleRun,
          ),
        ),
      ],
    ],
  );
  return _buildModalScaffold(
    context,
    body: Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.f1): _RunIntent(),
        SingleActivator(LogicalKeyboardKey.f2): _CopyIntent(),
        SingleActivator(LogicalKeyboardKey.escape): _CloseIntent(),
        SingleActivator(LogicalKeyboardKey.f3, includeRepeats: false):
            _PinIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _CopyIntent: CallbackAction<_CopyIntent>(
            onInvoke: (_) {
              state._handleCopy();
              return null;
            },
          ),
          _RunIntent: CallbackAction<_RunIntent>(
            onInvoke: (_) {
              state._runCommand();
              return null;
            },
          ),
          _CloseIntent: CallbackAction<_CloseIntent>(
            onInvoke: (_) {
              state._closeCommand();
              return null;
            },
          ),
          _PinIntent: CallbackAction<_PinIntent>(
            onInvoke: (_) {
              // The action returns synchronously; the placement write awaits
              // completion before selecting the new editing pin.
              unawaited(state._handlePin());
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (primaryFocusHasActiveTextComposition() &&
                (event.logicalKey == LogicalKeyboardKey.escape ||
                    keyboardLabelForEvent(event) == 'Enter' ||
                    event.logicalKey == LogicalKeyboardKey.f1)) {
              return KeyEventResult.skipRemainingHandlers;
            }
            if (node.hasPrimaryFocus &&
                isKeyboardPress(event) &&
                keyboardLabelForEvent(event) == 'Enter') {
              state._runCommand();
              return KeyEventResult.handled;
            }
            return state._handleAliasKey(event)
                ? KeyEventResult.handled
                : KeyEventResult.ignored;
          },
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // A resolved collection needs enough room for its list and
                // selected detail. Plain forms retain the compact dialog.
                final presentationWidth = tool.presentation == null
                    ? 664.0
                    : 1000.0;
                final presentationHeight = tool.presentation == null
                    ? 736.0
                    : 720.0;
                final narrow = constraints.maxWidth < 480;
                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: presentationWidth,
                      maxHeight: presentationHeight,
                    ),
                    child: Container(
                      margin: EdgeInsets.all(narrow ? 8 : 20),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black26,
                            blurRadius: 36,
                            offset: Offset(0, 14),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ExpandedModalHeader(
                            tokens: tokens,
                            tool: tool,
                            onClose: state._close,
                            title: webEntry == null
                                ? null
                                : isEnglish
                                ? webEntry.title
                                : toolMetadata(
                                    ref,
                                    tool,
                                    key: 'label',
                                    fallback: webEntry.title,
                                  ),
                            // Follow-up calls depend on their original result,
                            // host and bound arguments; they are not standalone
                            // shareable tool openings.
                            allowShare: state.widget.presentationCall == null,
                          ),
                          Flexible(
                            child: SingleChildScrollView(
                              padding: EdgeInsets.symmetric(
                                horizontal: narrow ? 16 : 24,
                                vertical: 20,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (description.isNotEmpty &&
                                      (webEntry != null ||
                                          !isImageConversionTool(tool.id)))
                                    _ToolDescription(description),
                                  if (state.widget.hostHint case final hint?
                                      when !ref
                                          .watch(hostAttachConfigProvider)
                                          .isConfigured)
                                    _ToolDescription(hint),
                                  if (tool.invoker != InvokerDto.external_ &&
                                      ref.watch(isWasmRuntimeProvider) &&
                                      !ref
                                          .watch(hostAttachConfigProvider)
                                          .isConfigured)
                                    if (ref.read(toolCapabilityFnProvider)(
                                          tool.id,
                                        )
                                        case DispatchCapabilityDto_Unsupported(
                                          :final reason,
                                        ) when hostAttachCanSolve(reason))
                                      const HostPairingButton(),
                                  ExternalReadinessPanel(tool: tool),
                                  if (toolkitState
                                      case ToolkitRuntimeDownloading(
                                        :final retrying,
                                      ))
                                    _ToolDescription(
                                      t(
                                        ref,
                                        retrying
                                            ? 'desktop.status.toolkit_retrying'
                                            : 'desktop.status.toolkit_downloading',
                                      ),
                                    )
                                  else if (toolkitState
                                      case ToolkitRuntimeActive(
                                        :final messageKey,
                                      ))
                                    _ToolDescription(t(ref, messageKey))
                                  else if (toolkitState
                                      case ToolkitRuntimeUnavailable(
                                        :final kind,
                                      ) when kind.canRetryDownload)
                                    _ToolDescription(
                                      '${t(ref, kind.messageKey)} ${t(ref, 'toolkit.retry_run')}',
                                    ),
                                  ExcludeFocus(
                                    excluding: state._pinPending,
                                    child: AbsorbPointer(
                                      absorbing: state._pinPending,
                                      child: PinDraftEditor(
                                        pinKey: pin,
                                        child: inputForm,
                                      ),
                                    ),
                                  ),
                                  if (state._phase.showsSpinner) ...[
                                    const SizedBox(height: 12),
                                    _LiveRunBlock(
                                      tail: state._tail,
                                      tokens: tokens,
                                      onCancel: state._runId == null
                                          ? null
                                          : state._handleCancel,
                                      cancelRequested: state._cancelRequested,
                                    ),
                                  ],
                                  if (pin != null)
                                    PinSaveStatus(pinKey: pin, toolId: toolId),
                                  if (state._outcome != null) ...[
                                    const SizedBox(height: 14),
                                    if (state._outcome!.error?.code ==
                                            hostAttachUnauthorizedCode ||
                                        state._outcome!.error?.code ==
                                            hostAttachUnreachableCode)
                                      const HostPairingButton(),
                                    OutcomeBlock(
                                      outcome: state._outcome!,
                                      touchActions: touchActions,
                                      stale: state._outcomeStale,
                                      inputUnknown: state._outcomeInputUnknown,
                                      restored: state._restoredOutcome,
                                      truncated: state._truncatedOutcome,
                                      outputFields: tool.outputFields,
                                      tool: tool,
                                      tokens: tokens,
                                      onRowAction:
                                          state._handlePresentationAction,
                                      onResultAction: (action) =>
                                          state._handlePresentationAction(
                                            action,
                                            null,
                                          ),
                                      onReadRowNavigate: (action, row) =>
                                          state._handlePresentationAction(
                                            action,
                                            row,
                                            singleClick: true,
                                          ),
                                    ),
                                    if (!state._outcome!.ok &&
                                        state._outcomeRunId != null)
                                      DiagnosticRunButton(
                                        runId: state._outcomeRunId!.value,
                                      ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          ExpandedModalFooter(
                            tokens: tokens,
                            tool: tool,
                            onPin: () => unawaited(state._handlePin()),
                            pinEnabled:
                                !state._phase.blocksRun && !state._pinPending,
                            editingPin: pin != null,
                            emphasizePin: readyToPin,
                            infoOpen: state._toolInfoOpen,
                            infoFocusNode: state._toolInfoFocus,
                            onToggleInfo: state._toggleToolInfo,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _buildModalScaffold(BuildContext context, {required Widget body}) {
  final dismissible = ModalRoute.of(context)?.barrierDismissible ?? false;
  return Scaffold(
    backgroundColor: Colors.transparent,
    body: dismissible
        ? Stack(
            fit: StackFit.expand,
            children: [
              // The fullscreen Scaffold intercepts pointers before they can
              // reach the route barrier. The barrier still owns semantics.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => unawaited(Navigator.of(context).maybePop()),
              ),
              body,
            ],
          )
        : body,
  );
}

/// Project reset removes this modal even when Settings is stacked above it.
void _closeModalRoute(BuildContext context) {
  final route = ModalRoute.of(context);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted && route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  });
}

class _ToolDescription extends StatelessWidget {
  const _ToolDescription(this.description);

  final String description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Text(description, style: Theme.of(context).textTheme.bodyMedium),
  );
}
