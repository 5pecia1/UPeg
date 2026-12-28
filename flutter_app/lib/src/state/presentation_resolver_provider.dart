/// Overridable seams for the pure Rust presentation resolvers.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/rust/canonical_tool_result_view.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/rust/api/tools/presentation_view.dart';

typedef PresentationRowsResolver =
    PresentationRowsDto Function({
      required String toolId,
      required String outputsJson,
    });

typedef PresentationBindingsResolver =
    ActionBindingResolutionDto Function({
      required String toolId,
      required String actionId,
      required String currentInputsJson,
      String? selectedRowJson,
      required String outputsJson,
    });

typedef PresentationViewResolver =
    PresentationViewDto Function({
      required String toolId,
      required String outputsJson,
    });

final presentationRowsResolverProvider = Provider<PresentationRowsResolver>(
  (ref) => resolveToolPresentationRows,
);

final presentationBindingsResolverProvider =
    Provider<PresentationBindingsResolver>((ref) => resolveToolActionBindings);

final presentationViewResolverProvider = Provider<PresentationViewResolver>(
  (ref) => resolveToolPresentationView,
);

/// Cached while the result is displayed, shared by the rich and table views.
final presentationResultProvider = Provider.autoDispose
    .family<
      ({String outputsJson, PresentationViewDto view}),
      ({String toolId, CanonicalToolResult outcome})
    >((ref, input) {
      final outputsJson = jsonEncode(input.outcome.jsonValues);
      final view = ref.watch(presentationViewResolverProvider)(
        toolId: input.toolId,
        outputsJson: outputsJson,
      );
      return (outputsJson: outputsJson, view: view);
    });

final presentationRawJsonProvider = Provider.autoDispose
    .family<String, CanonicalToolResult>(
      (ref, outcome) => outcome.canonicalJsonText(),
    );

final presentationRowsForResultProvider = Provider.autoDispose
    .family<
      PresentationRowsDto,
      ({String toolId, CanonicalToolResult outcome})
    >((ref, input) {
      final result = ref.watch(presentationResultProvider(input));
      return ref.watch(presentationRowsResolverProvider)(
        toolId: input.toolId,
        outputsJson: result.outputsJson,
      );
    });
