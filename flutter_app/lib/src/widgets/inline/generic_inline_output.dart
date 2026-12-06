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
                      fontFamily: upegMonoFontFamily,
                      fontFamilyFallback: upegMonoFontFamilyFallback,
                      color: tokens.fg3,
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
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
