/// Result block rendered under the expanded modal's form.
///
/// Split out of `expanded_modal_page.dart` to keep that page inside the
/// hand-written Dart file budget. Owns only presentation: the canonical
/// result is already shaped by `CanonicalToolResultView`.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart' show fileMetadataToolId;
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tools/presentation_view.dart';
import 'package:upeg/src/rust/canonical_tool_result_view.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/copy_to_clipboard_button.dart';
import 'package:upeg/src/widgets/copyable_outcome_text.dart';
import 'package:upeg/src/widgets/expanded_modal/error_details_block.dart';
import 'package:upeg/src/widgets/expanded_modal/file_metadata_output.dart';
import 'package:upeg/src/widgets/expanded_modal/structured_output.dart';
import 'package:upeg/src/widgets/expanded_modal/localized_fields.dart';
import 'package:upeg/src/widgets/expanded_modal/presentation_collection.dart';
import 'package:upeg/src/widgets/expanded_modal/presentation_table.dart';
import 'package:upeg/src/widgets/expanded_modal/rich_presentation.dart';
import 'package:upeg/src/state/presentation_resolver_provider.dart';

class OutcomeBlock extends ConsumerWidget {
  const OutcomeBlock({
    required this.outcome,
    this.touchActions = false,
    this.stale = false,
    this.inputUnknown = false,
    this.restored = false,
    this.truncated = false,
    required this.outputFields,
    required this.tool,
    required this.tokens,
    required this.onRowAction,
    required this.onResultAction,
    required this.onReadRowNavigate,
    super.key,
  });

  final CanonicalToolResult outcome;
  final bool touchActions;
  final bool stale;
  final bool inputUnknown;
  final bool restored;
  final bool truncated;
  final List<OutputFieldDto> outputFields;
  final ToolDto tool;
  final UpegTokens tokens;
  final void Function(PresentationActionDto action, PresentationTableRow row)
  onRowAction;
  final void Function(PresentationActionDto action) onResultAction;
  final void Function(PresentationActionDto action, PresentationTableRow row)
  onReadRowNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final headerColor = outcome.ok ? tokens.accent : tokens.warn;
    final headerText = outcome.ok
        ? t(ref, 'modal.outcome.ok')
        : t(ref, 'modal.outcome.error');
    final ClipboardWriter writer = ref.watch(clipboardWriterProvider);
    final successKey = copySuccessKeyForRelation(
      inputUnknown
          ? ResultInputRelation.unknown
          : stale
          ? ResultInputRelation.previous
          : ResultInputRelation.current,
    );
    final metadataValue = tool.id == fileMetadataToolId && outcome.ok
        ? outcome.structuredValues['result']
        : null;
    final isMetadata = metadataValue is Map<String, dynamic>;
    final outputRows = isMetadata
        ? <CanonicalOutputDisplayRow>[]
        : outcome.displayRows(localizedOutputFields(ref, tool, outputFields));
    final presentationResult =
        tool.presentation != null && outcome.ok && !isMetadata
        ? ref.watch(
            presentationResultProvider((toolId: tool.id, outcome: outcome)),
          )
        : null;
    final resolvedView = presentationResult?.view;
    final richView = resolvedView == null
        ? null
        : richPresentationViewFromDto(resolvedView, rawJson: null);
    final hasRichView =
        resolvedView?.diagnostics.isEmpty == true &&
        (richView?.hasContent ?? false);
    return Container(
      key: const Key('expanded-modal-outcome'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        color: tokens.surface2,
        borderRadius: BorderRadius.circular(UpegSizing.radius2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                outcome.ok ? Icons.check_circle_outline : Icons.error_outline,
                color: headerColor,
                size: 18,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      t(ref, 'modal.tag.output'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        headerText,
                        style: TextStyle(
                          color: headerColor,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!touchActions &&
                  (copyableOutcomeText(outcome) != null ||
                      outcome.errorMessage?.isNotEmpty == true))
                Expanded(
                  child: Text(
                    t(ref, 'modal.outcome.copy_hint'),
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.end,
                  ),
                ),
            ],
          ),
          for (final key in [
            if (restored) 'modal.outcome.restored',
            if (truncated) 'modal.outcome.truncated',
            if (stale) 'modal.outcome.stale',
            if (inputUnknown) 'modal.outcome.input_unknown',
          ])
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                t(ref, key),
                style: TextStyle(color: tokens.fg3, fontSize: 11),
              ),
            ),
          const SizedBox(height: 4),
          if (outcome.errorMessage != null && outcome.errorMessage!.isNotEmpty)
            _OutputBlock(
              label: t(ref, 'modal.outcome.error'),
              value: outcome.errorMessage!,
              tokens: tokens,
              writer: writer,
              successKey: successKey,
              showLabel: touchActions,
            ),
          if (outcome.errorDetailsText case final details?)
            ErrorDetailsBlock(details: details, tokens: tokens),
          if (resolvedView != null && resolvedView.diagnostics.isNotEmpty)
            for (final diagnostic in resolvedView.diagnostics)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  diagnostic,
                  style: TextStyle(color: tokens.warn, fontSize: 11),
                ),
              ),
          if (isMetadata)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: CopyToClipboardButton(
                    textToCopy: '',
                    textToCopyBuilder: () => const JsonEncoder.withIndent(
                      '  ',
                    ).convert(metadataValue),
                    writer: writer,
                    successKey: successKey,
                    showLabel: touchActions,
                  ),
                ),
                FileMetadataOutput(value: metadataValue, tokens: tokens),
              ],
            )
          else if (hasRichView)
            RichPresentationPanel(
              view: richView!,
              tokens: tokens,
              showRaw: false,
            )
          else
            for (final row in outputRows)
              if (row.field case final field?)
                StructuredOutputBlock(
                  key: ValueKey('expanded-modal-output-${row.id}'),
                  field: field,
                  entry: row.entry,
                  primary: row.isPrimary,
                  tokens: tokens,
                  writer: writer,
                  successKey: successKey,
                  showLabel: touchActions,
                )
              else
                _OutputBlock(
                  key: ValueKey('expanded-modal-output-${row.id}'),
                  label:
                      outputRows.length == 1 &&
                          row.isPrimary &&
                          row.id == 'result' &&
                          row.label == row.id
                      ? null
                      : row.label,
                  value: row.value,
                  primary: row.isPrimary,
                  tokens: tokens,
                  writer: writer,
                  successKey: successKey,
                  showLabel: touchActions,
                  canCopy:
                      row.entry.value is! CanonicalOutputValue_File &&
                      row.entry.value is! CanonicalOutputValue_EmbeddedView,
                ),
          PresentationCollection(
            tool: tool,
            outcome: outcome,
            tokens: tokens,
            onRowAction: onRowAction,
            onResultAction: onResultAction,
            onReadRowNavigate: onReadRowNavigate,
          ),
          if (hasRichView)
            RichPresentationRaw(
              raw: ref.watch(presentationRawJsonProvider(outcome)),
              tokens: tokens,
              label: t(ref, 'modal.presentation.raw_json'),
            ),
          if (!outcome.hasDisplayContent && !hasRichView)
            Text(
              t(ref, 'modal.no_output'),
              style: TextStyle(
                color: tokens.fg3,
                fontStyle: FontStyle.italic,
                fontSize: 13,
              ),
            ),
        ],
      ),
    );
  }
}

RichPresentationView richPresentationViewFromDto(
  PresentationViewDto dto, {
  required String? rawJson,
}) => RichPresentationView(
  title: dto.title,
  subtitle: dto.subtitle,
  status: dto.status == null
      ? null
      : PresentationStatus(
          label: dto.status!.label,
          tone: _tone(dto.status!.tone),
        ),
  summary: dto.summary
      .map(
        (field) =>
            PresentationTextValue(label: field.label, value: field.value),
      )
      .toList(growable: false),
  notices: dto.notices
      .map(
        (notice) =>
            PresentationNotice(text: notice.text, tone: _tone(notice.severity)),
      )
      .toList(growable: false),
  detail: dto.detail == null ? null : _detail(dto.detail!),
  // A rich metadata declaration is the explicit signal that raw output may
  // move behind disclosure. Resolver diagnostics keep the legacy result open.
  rawJson: dto.diagnostics.isEmpty ? rawJson : null,
);

PresentationDetail _detail(PresentationDetailDto dto) => PresentationDetail(
  fields: dto.fields
      .map(
        (field) =>
            PresentationTextValue(label: field.label, value: field.value),
      )
      .toList(growable: false),
  markdown: dto.markdown,
  diff: dto.diff,
);

PresentationTone _tone(String value) => switch (value) {
  'success' => PresentationTone.success,
  'warning' => PresentationTone.warning,
  'error' => PresentationTone.error,
  _ => PresentationTone.neutral,
};

class _OutputBlock extends StatelessWidget {
  const _OutputBlock({
    required this.label,
    required this.value,
    required this.tokens,
    required this.writer,
    this.primary = false,
    this.successKey = 'clipboard.copied',
    this.canCopy = true,
    this.showLabel = false,
    super.key,
  });

  final String? label;
  final String value;
  final UpegTokens tokens;
  final ClipboardWriter writer;
  final bool primary;
  final String successKey;
  final bool canCopy;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final copy = CopyToClipboardButton(
      textToCopy: canCopy ? value : '',
      writer: writer,
      successKey: successKey,
      showLabel: showLabel,
    );
    // SelectionArea keeps the active web input in the accessibility tree.
    final content = SelectionArea(
      child: Text(
        value,
        style: TextStyle(
          fontFamily: upegMonoFontFamily,
          fontFamilyFallback: upegMonoFontFamilyFallback,
          fontSize: 13,
          color: tokens.fg,
        ),
      ),
    );
    // The canonical fallback uses "result" as a machine key. A lone
    // unlabelled value needs no extra label between Output and the value.
    final heading = label;
    if (heading == null) {
      return Row(
        children: [
          Expanded(child: content),
          copy,
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: OutputLabel(label: heading, primary: primary),
              ),
              copy,
            ],
          ),
          const SizedBox(height: 2),
          content,
        ],
      ),
    );
  }
}
