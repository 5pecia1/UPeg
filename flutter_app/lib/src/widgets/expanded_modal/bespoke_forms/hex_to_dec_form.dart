/// Bespoke form widget for the `num.hex_to_decimal` tool (Batch K3 / I03).
///
/// The value field is a single TextField that decodes the hex input
/// live on every keystroke, the decimal preview sits underneath, and
/// F1 re-runs the result. The modal owns F2 so it copies its run outcome.
/// F1 also dispatches the
/// real tool via the existing `onSubmit` seam so the modal can render
/// the canonical output block + embed.
///
/// Type-system notes:
/// - The local `_result` field is a [HexDecodeResult] sealed variant —
///   the UI dispatches on it via a switch (no stringly-typed flags).
/// - `onSubmit` hands a [ToolArgs] envelope back to the modal host. The
///   JSON dictionary contains `{'input': '<raw input>'}`, but
///   `Map<String, dynamic>` no longer leaks through the widget API.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/expanded_modal/bespoke_forms/hex_decode_result.dart';
import 'package:upeg/src/widgets/expanded_modal/tool_args.dart';
import 'package:upeg/src/widgets/expanded_modal/primary_button.dart';

/// Argument key submitted to `dispatchTool`. Must match the tool's input
/// field declared on the Rust side (`#[tool(inputs = [required input: …])]`,
/// read via `read_str(args, "input")`). Submitting `value` here dispatched
/// num.hex_to_decimal on an empty input because the runtime never read that key.
const String hexToDecInputArgKey = 'input';

class HexToDecForm extends ConsumerStatefulWidget {
  const HexToDecForm({
    required this.tool,
    required this.onSubmit,
    this.onInputChanged,
    this.initialInput,
    super.key,
  });

  final ToolDto tool;
  final void Function(ToolArgs args) onSubmit;

  /// Receives the current raw input on every edit, including invalid text.
  /// The host can persist an in-progress draft without waiting for Run.
  final ValueChanged<ToolArgs>? onInputChanged;

  /// Deep-link / pin pre-fill. Carries a single value (the raw hex string
  /// under the tool's input-field key); the form seeds its input with it so
  /// a `upeg://open?...&input=0x2a` link opens with the value already typed.
  final ToolArgs? initialInput;

  @override
  ConsumerState<HexToDecForm> createState() => _HexToDecFormState();
}

class _RunIntent extends Intent {
  const _RunIntent();
}

class _HexToDecFormState extends ConsumerState<HexToDecForm> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode(debugLabel: 'hex-input');
  HexDecodeResult _result = const HexDecodeResult.empty();

  @override
  void initState() {
    super.initState();
    // Seed the pre-fill before wiring the listener so we set `_result`
    // directly here rather than through `_onInputChanged`'s `setState`,
    // which is illegal during initState.
    final String? seed = _seedFromInitialInput();
    if (seed != null) {
      _input.text = seed;
      _result = decodeHex(seed);
    }
    _input.addListener(_onInputChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  /// The single pre-fill value, independent of its arg-key. `initialInput`
  /// carries exactly one entry (the raw input under the tool's field key),
  /// so reading the first non-empty string value avoids hard-coding the key.
  String? _seedFromInitialInput() {
    final values = widget.initialInput?.toJsonObject().values;
    if (values == null || values.isEmpty) return null;
    final Object? first = values.first;
    return first is String && first.isNotEmpty ? first : null;
  }

  @override
  void dispose() {
    _input.removeListener(_onInputChanged);
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    setState(() {
      _result = decodeHex(_input.text);
    });
    widget.onInputChanged?.call(
      ToolArgs.fromJsonObject(<String, Object?>{
        hexToDecInputArgKey: _input.text,
      }),
    );
  }

  void _handleRun() {
    if (_result is! HexDecodeOk || primaryFocusHasActiveTextComposition()) {
      return;
    }
    widget.onSubmit(
      ToolArgs.fromJsonObject(<String, Object?>{
        hexToDecInputArgKey: _input.text,
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.f1): _RunIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _RunIntent: CallbackAction<_RunIntent>(
            onInvoke: (_) {
              _handleRun();
              return null;
            },
          ),
        },
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (primaryFocusHasActiveTextComposition() &&
                (event.logicalKey == LogicalKeyboardKey.f1 ||
                    event.logicalKey == LogicalKeyboardKey.escape ||
                    keyboardLabelForEvent(event) == 'Enter')) {
              return KeyEventResult.skipRemainingHandlers;
            }
            return KeyEventResult.ignored;
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Boundary keeps the web semantics text editor stable when
              // the sibling preview or Run state changes during typing.
              Semantics(
                container: true,
                child: TextField(
                  key: const Key('hex-to-dec-input'),
                  controller: _input,
                  focusNode: _inputFocus,
                  style: TextStyle(
                    fontFamily: upegMonoFontFamily,
                    fontFamilyFallback: upegMonoFontFamilyFallback,
                    fontSize: 14,
                    color: tokens.fg,
                  ),
                  decoration: InputDecoration(
                    labelText: tMetadata(
                      ref,
                      'tool.num.hex_to_decimal.input.input.label',
                      'Hex',
                    ),
                    hintText: '0xff',
                    helperText: _result is HexDecodeError
                        ? null
                        : t(ref, 'modal.hex.hint'),
                    errorText: switch (_result) {
                      HexDecodeError(:final messageKey) => t(ref, messageKey),
                      _ => null,
                    },
                    filled: true,
                    fillColor: tokens.surface2,
                    helperMaxLines: 2,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(UpegSizing.radius2),
                      borderSide: BorderSide(color: tokens.fieldOutline),
                    ),
                  ),
                ),
              ),
              if (_result is HexDecodeOk) ...[
                const SizedBox(height: 10),
                _PreviewBlock(result: _result, tokens: tokens),
              ],
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: ExpandedModalPrimaryButton(
                  key: const Key('hex-to-dec-run-btn'),
                  enabled: _result is HexDecodeOk,
                  label: t(ref, 'modal.action.run_short'),
                  trailingHint: expandedModalUsesTouchActions(context)
                      ? null
                      : '[F1]',
                  onPressed: _handleRun,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewBlock extends ConsumerWidget {
  const _PreviewBlock({required this.result, required this.tokens});

  final HexDecodeResult result;
  final UpegTokens tokens;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = result;
    switch (r) {
      case HexDecodeEmpty() || HexDecodeError():
        return const SizedBox.shrink();
      case HexDecodeOk():
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: tokens.bg2,
            border: Border.all(color: tokens.line),
            borderRadius: BorderRadius.circular(UpegSizing.radius1),
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  t(ref, 'modal.hex.preview_label'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                // Preview is readable but not a second tab stop or text
                // editor. The canonical output below Run remains selectable.
                child: Text(
                  r.decimal.toString(),
                  style: TextStyle(
                    fontFamily: upegMonoFontFamily,
                    fontFamilyFallback: upegMonoFontFamilyFallback,
                    fontSize: 13,
                    color: tokens.fg,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }
}
