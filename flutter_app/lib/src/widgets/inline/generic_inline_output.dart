part of 'generic_inline_pin_body.dart';

Widget _inlineOutputRows(
  BuildContext context,
  WidgetRef ref,
  ToolDto tool,
  CanonicalToolResult result,
  UpegTokens tokens,
) {
  final rows = result.displayRows(
    localizedOutputFields(ref, tool, tool.outputFields),
  );
  final values = rows.isNotEmpty
      ? [
          for (final row in rows)
            (
              id: row.id,
              label: row.label,
              value: row.value,
              description: row.field?.description ?? '',
            ),
        ]
      : result.primaryOutputText.isEmpty
      ? <({String id, String label, String value, String description})>[]
      : [
          (
            id: result.primaryOutputId ?? _inlineFallbackOutputId,
            label: result.primaryOutput?.label ?? _inlineFallbackOutputId,
            value: result.primaryOutputText,
            description: '',
          ),
        ];
  if (values.isEmpty) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final row in values)
        Padding(
          padding: const EdgeInsets.only(bottom: _inlineOutputRowGap),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Tooltip(
                  message: row.description,
                  child: Text(
                    '${row.label}: ',
                    maxLines: _inlineSingleLine,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: tokens.fg3,
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  row.value,
                  key: inlineOutputValueKey(row.id),
                  maxLines: _inlineSingleLine,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: upegMonoFontFamily,
                    fontFamilyFallback: upegMonoFontFamilyFallback,
                    color: tokens.fg,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

extension _InlineOutputDetails on _GenericInlinePinBodyState {
  Widget _output(
    UpegTokens tokens,
    CanonicalToolResult? result,
    PinOutcome? saved,
    ResultInputRelation relation,
    bool compact, {
    _InlineFace? face,
    bool previousInReadout = false,
    Widget? sourceHint,
  }) {
    final stale = relation == ResultInputRelation.previous;
    if (result == null) {
      if (face == null &&
          widget.tool.source is SourceDto_UserInput &&
          !_requiresApproval &&
          widget.tool.inputFields.isNotEmpty &&
          Focus.maybeOf(context)?.hasFocus == true &&
          !_running) {
        return ExcludeSemantics(
          child: Text(
            t(ref, 'workspace.run_on_input'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        );
      }
      return const SizedBox.shrink();
    }
    final statusStyle = face == null
        ? null
        : TextStyle(color: tokens.fg3, fontSize: 11, height: 1.2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t(ref, switch (relation) {
                        ResultInputRelation.current =>
                          'inline.result.current_short',
                        ResultInputRelation.previous =>
                          'inline.result.previous_short',
                        ResultInputRelation.unknown =>
                          'inline.result.unknown_short',
                      }),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.fg3,
                        fontSize: 11,
                        height: 1.2,
                      ),
                    ),
                    Text(
                      result.primaryOutputText,
                      key: inlineOutputValueKey(
                        result.primaryOutputId ?? _inlineFallbackOutputId,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.fg,
                        fontSize: 12,
                        height: 1.2,
                        fontFamily: upegMonoFontFamily,
                        fontFamilyFallback: upegMonoFontFamilyFallback,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ?sourceHint,
        if (stale && !previousInReadout)
          Text(
            t(ref, 'modal.outcome.stale'),
            key: const Key('inline-result-stale'),
            style: statusStyle,
          ),
        if (relation == ResultInputRelation.unknown)
          Text(
            t(ref, 'modal.outcome.input_unknown'),
            key: const Key('inline-result-input-unknown'),
            style: statusStyle,
          ),
        if (saved is RestoredOutcome &&
            ((!compact && face == null) || saved.truncated))
          Text(
            t(
              ref,
              saved.truncated
                  ? 'modal.outcome.truncated'
                  : 'modal.outcome.restored',
            ),
            key: const Key('inline-result-restored'),
            style: statusStyle,
          ),
        if (!compact && (face == null || !result.ok)) ...[
          Align(
            alignment: Alignment.centerRight,
            child: _copyResultButton(result, relation),
          ),
          if (result.ok) _renderResult(result, tokens),
        ],
      ],
    );
  }
}
