/// Active project context for the desktop UI.
///
/// The native layer owns discovery, manifest parsing, tool conflict policy,
/// and runtime replacement.  Flutter only presents that state and asks the
/// native layer to validate, activate, close, or persist an explicit choice.
/// Keeping this seam injectable makes the UI testable before FRB bindings are
/// regenerated for the project API.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/rust/api/project.dart' as frb;
import 'package:upeg/src/state/boards_provider.dart';
import 'package:upeg/src/state/current_board_provider.dart';
import 'package:upeg/src/state/layout_provider.dart';
import 'package:upeg/src/state/inline_draft_provider.dart';
import 'package:upeg/src/state/last_outcome_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/state/tools_provider.dart';

enum ProjectToolChoice { global, project }

final class ProjectToolConflict {
  const ProjectToolConflict({
    required this.toolId,
    required this.globalSource,
    required this.projectSource,
    this.selected,
  });

  final String toolId;
  final String globalSource;
  final String projectSource;
  final ProjectToolChoice? selected;

  bool get needsChoice => selected == null;

  ProjectToolConflict withChoice(ProjectToolChoice value) =>
      ProjectToolConflict(
        toolId: toolId,
        globalSource: globalSource,
        projectSource: projectSource,
        selected: value,
      );
}

final class ProjectDefinition {
  const ProjectDefinition({
    required this.root,
    required this.name,
    required this.boardCount,
    required this.toolkits,
    this.conflicts = const [],
  });

  final String root;
  final String name;
  final int boardCount;
  final List<String> toolkits;
  final List<ProjectToolConflict> conflicts;
}

final class ProjectActivation {
  const ProjectActivation({
    required this.project,
    this.loadedToolIds = const [],
    this.failed = const [],
  });

  final ProjectDefinition project;
  final List<String> loadedToolIds;
  final List<String> failed;
}

sealed class ProjectOpenResult {
  const ProjectOpenResult();
}

final class ProjectNeedsChoices extends ProjectOpenResult {
  const ProjectNeedsChoices(this.definition);
  final ProjectDefinition definition;
}

final class ProjectOpened extends ProjectOpenResult {
  const ProjectOpened(this.activation);
  final ProjectActivation activation;
}

/// Typed native boundary. Tests replace this provider with a small in-memory
/// fake while production delegates to FRB below.
abstract interface class ProjectContextApi {
  Future<ProjectDefinition?> current();
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  );
  Future<ProjectDefinition> validateRoot(String root);
  Future<ProjectActivation> activate(String root);
  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  });
  Future<void> close();
}

final projectContextApiProvider = Provider<ProjectContextApi>(
  (ref) => const FrbProjectContextApi(),
);

/// Production FRB adapter. All mutation and validation remain native; Dart
/// only maps generated transport DTOs into the UI's compact presentation
/// models.
final class FrbProjectContextApi implements ProjectContextApi {
  const FrbProjectContextApi();

  @override
  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) async {
    final result = await frb.openProject(
      root: root,
      choices: choices.map((id, choice) => MapEntry(id, _choiceDto(choice))),
    );
    return switch (result) {
      frb.ProjectOpenDto_NeedsChoices(:final definition) => ProjectNeedsChoices(
        _definition(definition),
      ),
      frb.ProjectOpenDto_Activated(:final activation, :final definition) =>
        ProjectOpened(
          ProjectActivation(
            project: definition == null
                ? ProjectDefinition(
                    root: activation.root,
                    name: activation.name,
                    boardCount: 0,
                    toolkits: const [],
                    conflicts: activation.conflicts
                        .map(_conflict)
                        .toList(growable: false),
                  )
                : _definition(definition),
            loadedToolIds: activation.loadedToolIds,
            failed: activation.failed,
          ),
        ),
    };
  }

  @override
  Future<ProjectDefinition?> current() async {
    final dto = await frb.currentProjectDefinition();
    return dto == null ? null : _definition(dto);
  }

  @override
  Future<ProjectDefinition> validateRoot(String root) async =>
      _definition(await frb.validateProjectRoot(root: root));

  @override
  Future<ProjectActivation> activate(String root) async {
    final activation = await frb.activateProject(root: root);
    return await _activation(activation);
  }

  @override
  Future<void> close() async => await frb.closeProject();

  @override
  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  }) async => _activation(
    await frb.setProjectToolChoice(
      root: root,
      toolId: toolId,
      choice: _choiceDto(choice),
    ),
  );

  Future<ProjectActivation> _activation(
    frb.ProjectActivationDto activation,
  ) async {
    // A successful native activation always installs its definition. Reading
    // it here gives the UI the complete board/toolkit details without
    // duplicating that state in the activation transport DTO.
    final project = await frb.currentProjectDefinition();
    if (project == null) {
      throw StateError(
        'Native project activation completed without a context.',
      );
    }
    return ProjectActivation(
      project: _definition(project),
      loadedToolIds: activation.loadedToolIds,
      failed: activation.failed,
    );
  }
}

ProjectDefinition _definition(frb.ProjectDefinitionDto dto) =>
    ProjectDefinition(
      root: dto.root,
      name: dto.name,
      boardCount: dto.boardCount,
      toolkits: dto.toolkits
          .map((toolkit) => toolkit.path)
          .toList(growable: false),
      conflicts: dto.conflicts.map(_conflict).toList(growable: false),
    );

ProjectToolConflict _conflict(frb.ProjectConflictDto dto) =>
    ProjectToolConflict(
      toolId: dto.toolId,
      globalSource: dto.globalSource,
      projectSource: dto.projectSource,
      selected: switch (dto.choice) {
        frb.ProjectToolChoiceDto.global => ProjectToolChoice.global,
        frb.ProjectToolChoiceDto.project => ProjectToolChoice.project,
        null => null,
      },
    );

frb.ProjectToolChoiceDto _choiceDto(ProjectToolChoice choice) =>
    switch (choice) {
      ProjectToolChoice.global => frb.ProjectToolChoiceDto.global,
      ProjectToolChoice.project => frb.ProjectToolChoiceDto.project,
    };

/// The currently active project, or `null` for the global desktop context.
final projectContextProvider =
    AsyncNotifierProvider<ProjectContextNotifier, ProjectDefinition?>(
      ProjectContextNotifier.new,
    );

class ProjectContextChanging extends Notifier<bool> {
  @override
  bool build() => false;
  void setChanging(bool changing) => state = changing;
}

final projectContextChangingProvider =
    NotifierProvider<ProjectContextChanging, bool>(ProjectContextChanging.new);

class ProjectContextNotifier extends AsyncNotifier<ProjectDefinition?> {
  @override
  Future<ProjectDefinition?> build() =>
      ref.watch(projectContextApiProvider).current();

  Future<ProjectDefinition> validateRoot(String root) {
    return ref.read(projectContextApiProvider).validateRoot(root);
  }

  bool _changing = false;

  Future<T> _changeContext<T>(
    Future<T> Function() operation, {
    bool Function(T)? didCommit,
    void Function(T)? onCommit,
  }) async {
    if (_changing) throw StateError('A project change is already in progress');
    _changing = true;
    ref.read(projectContextChangingProvider.notifier).setChanging(true);
    final outcomes = ref.read(lastOutcomeProvider.notifier);
    outcomes.beginContextChange();
    var committed = false;
    try {
      await _flushDraftsBeforeContextChange();
      final result = await operation();
      committed = didCommit?.call(result) ?? true;
      if (committed) onCommit?.call(result);
      return result;
    } finally {
      outcomes.endContextChange(committed: committed);
      _changing = false;
      if (ref.mounted) {
        ref.read(projectContextChangingProvider.notifier).setChanging(false);
      }
    }
  }

  Future<ProjectOpenResult> open(
    String root,
    Map<String, ProjectToolChoice> choices,
  ) => _changeContext(
    () => ref.read(projectContextApiProvider).open(root, choices),
    didCommit: (result) => result is ProjectOpened,
    onCommit: (result) {
      state = AsyncData((result as ProjectOpened).activation.project);
      _refreshProjectBoundViews();
    },
  );

  Future<ProjectActivation> activate(String root) => _changeContext(
    () => ref.read(projectContextApiProvider).activate(root),
    onCommit: (activation) {
      state = AsyncData(activation.project);
      _refreshProjectBoundViews();
    },
  );

  Future<ProjectActivation> setToolChoice({
    required String root,
    required String toolId,
    required ProjectToolChoice choice,
  }) => _changeContext(
    () => ref
        .read(projectContextApiProvider)
        .setToolChoice(root: root, toolId: toolId, choice: choice),
    onCommit: (activation) {
      state = AsyncData(activation.project);
      _refreshProjectBoundViews();
    },
  );

  Future<void> close() => _changeContext<void>(
    () => ref.read(projectContextApiProvider).close(),
    onCommit: (_) {
      state = const AsyncData(null);
      _refreshProjectBoundViews();
    },
  );

  /// Draft saves resolve their storage namespace from the process context at
  /// write time, so pending ones must reach the old namespace before the
  /// native call replaces it.
  Future<void> _flushDraftsBeforeContextChange() async {
    final drafts = ref.read(inlineDraftProvider);
    drafts.flushAll();
    if (drafts.hasSaveFailures) {
      throw StateError('Pending draft persistence failed');
    }
    await ref.read(lastOutcomeProvider.notifier).flushAll();
  }

  void _refreshProjectBoundViews() {
    ref.read(lastOutcomeProvider.notifier).resetMemory();
    ref.read(inlineDraftProvider).resetMemory();
    ref.invalidate(toolsProvider);
    ref.invalidate(boardsProvider);
    ref.invalidate(layoutProvider);
    ref.invalidate(boardTagCountsProvider);
    ref.invalidate(tagOptionsForBoardProvider);
    ref.read(currentBoardKeyProvider.notifier).clear();
  }
}
