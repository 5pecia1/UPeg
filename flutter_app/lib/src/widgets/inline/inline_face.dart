part of 'generic_inline_pin_body.dart';

/// Whether a phone board lays out the field and its scalar result on one row.
bool inlineHasSideBySideResult(String toolId) =>
    _InlineFace.forTool(toolId)?.showsSingleValue ?? false;

/// Board layouts for built-ins whose output shape is fixed by the tool.
enum _InlineFace {
  decode(labelKey: 'pin.result.plain_text'),
  encode(outputUnit: 'Base64'),
  binaryToDecimal(inputUnit: 'BIN', outputUnit: 'DEC'),
  decimalToBinary(inputUnit: 'DEC', outputUnit: 'BIN'),
  decimalToHex(inputUnit: 'DEC', outputUnit: 'HEX'),
  hexToDecimal(inputUnit: 'HEX', outputUnit: 'DEC'),
  json(labelKey: 'pin.result.formatted_json'),
  regex(labelKey: 'tool.text.regex_match.output.result.label');

  const _InlineFace({this.inputUnit, this.outputUnit, this.labelKey});

  final String? inputUnit;
  final String? outputUnit;
  final String? labelKey;

  bool get showsSingleValue => this != json && this != regex;
  bool get isNumeric => inputUnit != null;

  static _InlineFace? forTool(String id) => switch (id) {
    'convert.base64_decode' => decode,
    'convert.base64_encode' => encode,
    'num.binary_to_decimal' => binaryToDecimal,
    'num.decimal_to_binary' => decimalToBinary,
    'num.decimal_to_hex' => decimalToHex,
    'num.hex_to_decimal' => hexToDecimal,
    'convert.json_format' => json,
    'text.regex_match' => regex,
    _ => null,
  };
}

Widget _preferredInlineOutput(
  BuildContext context,
  WidgetRef ref,
  _InlineFace face,
  CanonicalToolResult result,
  Widget copyButton,
  bool mobile, {
  required bool previous,
  required String? restoredLabel,
  required double jsonPreviewHeight,
}) {
  final tokens = context.upeg;
  final key = inlineOutputValueKey(
    result.primaryOutput?.id ?? _inlineFallbackOutputId,
  );
  final outputLabel = face.outputUnit ?? t(ref, face.labelKey!);
  final label = Text(
    previous ? t(ref, 'inline.result.previous_short') : outputLabel,
    key: previous ? const Key('inline-result-stale') : null,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: (face.isNumeric ? _dataStyle : const TextStyle()).copyWith(
      color: tokens.fg3,
      fontSize: 12,
      height: 1.15,
    ),
  );
  final text = face == _InlineFace.json
      ? _jsonResult(result)
      : result.primaryOutputText;
  final resultStatus = [
    if (previous) t(ref, 'modal.outcome.stale'),
    ?restoredLabel,
  ];
  final statusHint = resultStatus.isEmpty ? null : resultStatus.join(' · ');
  if (face == _InlineFace.json) {
    final codeStyle = _dataStyle.copyWith(
      color: tokens.fg,
      fontSize: mobile ? 14 : 15,
      height: mobile ? 1.6 : 1.78,
    );
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: label),
              copyButton,
            ],
          ),
          if (text case final json?)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: jsonPreviewHeight),
              child: SingleChildScrollView(
                key: ValueKey(result),
                primary: false,
                child: Semantics(
                  hint: statusHint,
                  child: Tooltip(
                    message: statusHint ?? '',
                    excludeFromSemantics: true,
                    child: Text.rich(
                      _jsonSpans(json, tokens),
                      key: key,
                      style: codeStyle,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
  final value = Text(
    text == null || text.isEmpty ? '—' : text,
    key: key,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: (face == _InlineFace.decode ? const TextStyle() : _dataStyle)
        .copyWith(
          color: tokens.result,
          fontSize: switch (face) {
            _ when face.isNumeric => mobile ? 21 : 26,
            _InlineFace.decode => mobile ? 21 : 23,
            _InlineFace.encode => mobile ? 16 : 19,
            _ => 13,
          },
          height: 1.2,
          fontWeight: face == _InlineFace.decode
              ? FontWeight.w700
              : FontWeight.w500,
        ),
  );
  final Widget readout;
  if (face.isNumeric && !mobile) {
    readout = Row(
      spacing: 10,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(child: value),
        label,
      ],
    );
  } else {
    readout = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [label, value],
    );
  }
  return Semantics(
    liveRegion: true,
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            hint: statusHint,
            child: Tooltip(
              message: [
                ...resultStatus,
                if (previous) outputLabel,
                ?text,
              ].join(' · '),
              excludeFromSemantics: true,
              child: readout,
            ),
          ),
        ),
        copyButton,
      ],
    ),
  );
}

const _dataStyle = TextStyle(
  fontFamily: upegMonoFontFamily,
  fontFamilyFallback: upegMonoFontFamilyFallback,
);

final _jsonToken = RegExp(
  r'("(?:[^"\\]|\\.)*")|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|(true|false|null)|[{}\[\],:]',
);

String? _jsonResult(CanonicalToolResult result) {
  final value = result.primaryOutput?.value;
  if (value is! CanonicalOutputValue_Json) return copyableOutcomeText(result);
  // Formatting the wire tokens keeps the Rust result's numeric precision.
  final matches = _jsonToken.allMatches(value.value).toList(growable: false);
  if (matches.isEmpty) return value.value;
  final formatted = StringBuffer();
  var depth = 0;
  for (var i = 0; i < matches.length; i++) {
    final token = matches[i][0]!;
    final previous = i == 0 ? '' : matches[i - 1][0]!;
    switch (token) {
      case '}' || ']':
        depth--;
        if (depth < 0) return value.value;
        if (previous != '{' && previous != '[') {
          formatted.write('\n${'  ' * depth}');
        }
      default:
        if (previous == '{' || previous == '[' || previous == ',') {
          formatted.write('\n${'  ' * depth}');
        }
    }
    formatted.write(token);
    if (token == '{' || token == '[') depth++;
    if (token == ':') formatted.write(' ');
  }
  return depth == 0 ? formatted.toString() : value.value;
}

TextSpan _jsonSpans(String text, UpegTokens tokens) {
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in _jsonToken.allMatches(text)) {
    if (end < match.start) {
      spans.add(TextSpan(text: text.substring(end, match.start)));
    }
    final next = match.end < text.length ? text[match.end] : '';
    final color = switch (match) {
      _ when match[1] != null =>
        next == ':' ? tokens.syntaxKey : tokens.syntaxString,
      _ when match[2] != null => tokens.syntaxNumber,
      _ when match[3] != null => tokens.syntaxLiteral,
      _ => null,
    };
    spans.add(
      TextSpan(
        text: match[0],
        style: color == null ? null : TextStyle(color: color),
      ),
    );
    end = match.end;
  }
  if (end < text.length) spans.add(TextSpan(text: text.substring(end)));
  return TextSpan(children: spans);
}
