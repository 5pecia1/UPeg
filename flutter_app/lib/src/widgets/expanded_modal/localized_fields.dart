import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/rust/api/tools.dart';

/// Localized presentation copies; keys and field types remain canonical.
List<OutputFieldDto> localizedOutputFields(
  WidgetRef ref,
  ToolDto tool,
  List<OutputFieldDto> fields,
) => [
  for (final field in fields)
    OutputFieldDto(
      key: field.key,
      label: toolMetadata(
        ref,
        tool,
        key: 'label',
        fallback: field.label,
        fieldKey: field.key,
        output: true,
      ),
      description: toolMetadata(
        ref,
        tool,
        key: 'description',
        fallback: field.description ?? '',
        fieldKey: field.key,
        output: true,
      ),
      fieldType: field.fieldType,
    ),
];
