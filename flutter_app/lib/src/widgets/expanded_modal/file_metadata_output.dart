import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

class FileMetadataOutput extends ConsumerWidget {
  const FileMetadataOutput({
    required this.value,
    required this.tokens,
    super.key,
  });

  final Map<String, dynamic> value;
  final UpegTokens tokens;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = value['file'];
    final summary = value['summary'];
    final tags = value['tags'];
    final warnings = value['warnings'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (file is Map) ...[
          Text(t(ref, 'metadata.file'), style: TextStyle(color: tokens.fg3)),
          for (final entry in file.entries)
            _metadataRow(tokens, t(ref, 'metadata.${entry.key}'), entry.value),
        ],
        if (summary is Map && summary.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(t(ref, 'metadata.summary'), style: TextStyle(color: tokens.fg3)),
          for (final entry in summary.entries)
            _metadataRow(tokens, t(ref, 'metadata.${entry.key}'), entry.value),
        ],
        if (warnings is List && warnings.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            t(ref, 'metadata.warnings'),
            style: TextStyle(color: tokens.warn),
          ),
          for (final warning in warnings)
            Text(warning.toString(), style: TextStyle(color: tokens.warn)),
        ],
        if (tags is Map && tags.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(t(ref, 'metadata.details'), style: TextStyle(color: tokens.fg3)),
          for (final group in tags.entries)
            if (group.value is Map)
              _MetadataGroup(
                name: group.key.toString(),
                tags: group.value as Map<Object?, Object?>,
                tokens: tokens,
              ),
        ],
      ],
    );
  }
}

Widget _metadataRow(UpegTokens tokens, String label, Object? value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Text(label, style: TextStyle(color: tokens.fg3)),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: SelectableText(
          value is Map || value is List ? jsonEncode(value) : '$value',
          style: TextStyle(color: tokens.fg),
        ),
      ),
    ],
  ),
);

class _MetadataGroup extends StatefulWidget {
  const _MetadataGroup({
    required this.name,
    required this.tags,
    required this.tokens,
  });
  final String name;
  final Map<Object?, Object?> tags;
  final UpegTokens tokens;

  @override
  State<_MetadataGroup> createState() => _MetadataGroupState();
}

class _MetadataGroupState extends State<_MetadataGroup> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(widget.name),
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(left: 12),
    onExpansionChanged: (value) => setState(() => expanded = value),
    children: expanded
        ? [
            for (final tag in widget.tags.entries)
              _metadataRow(widget.tokens, tag.key.toString(), tag.value),
          ]
        : const [],
  );
}
