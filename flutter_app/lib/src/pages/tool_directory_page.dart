import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/identity.dart';
import 'package:upeg/src/keyboard/keyboard_command_resolver.dart';
import 'package:upeg/src/platform/web_tool_home.dart';
import 'package:upeg/src/rust/api/i18n.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/locale_provider.dart';
import 'package:upeg/src/state/pegboard_mutations_provider.dart';
import 'package:upeg/src/state/pin_provider.dart';
import 'package:upeg/src/theme/tool_icons.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/palette/tool_open_label.dart';
import 'package:upeg/src/widgets/palette/tool_search_field.dart';

class ToolDirectoryPage extends ConsumerStatefulWidget {
  const ToolDirectoryPage({
    required this.onOpenTool,
    this.onRevealPin,
    super.key,
  });

  final Future<void> Function(String toolId) onOpenTool;
  final ValueChanged<PinKey>? onRevealPin;

  @override
  ConsumerState<ToolDirectoryPage> createState() => _ToolDirectoryPageState();
}

class _Entry {
  const _Entry(
    this.id,
    this.toolkit,
    this.label,
    this.description,
    this.tags,
    this.available,
    this.requiresHost,
  );
  final String id, toolkit, label, description;
  final List<String> tags;
  final bool available, requiresHost;
}

class _ProjectedEntry {
  const _ProjectedEntry(
    this.entry,
    this.label,
    this.description,
    this.names,
    this.other,
  );
  final _Entry entry;
  final String label, description;
  final List<String> names, other;
}

final _directoryProvider =
    Provider<
      AsyncValue<({List<_ProjectedEntry> entries, Map<String, String> groups})>
    >((ref) {
      final tools = ref.watch(toolsProvider);
      final locale = ref.watch(localeProvider);
      final search = ref.watch(paletteSearcherProvider);
      final translate = ref.watch(i18nTranslateOverride);
      String tr(String key, String fallback, LocaleDto lang) {
        final value = translate(key, lang);
        return metadataOrFallback(value, key, fallback);
      }

      return tools.whenData((items) {
        final desktopIds = kIsWeb
            ? <String>{}
            : search('').map((hit) => hit.id).toSet();
        final byId = <String, ToolDto>{for (final tool in items) tool.id: tool};
        final entries = <_Entry>[];
        if (kIsWeb) {
          for (final published in publishedWebTools) {
            final tool = byId[published.id];
            entries.add(
              _Entry(
                published.id,
                tool?.toolkit ?? published.id.split('.').first,
                tool?.label.isNotEmpty == true ? tool!.label : published.title,
                tool?.description.isNotEmpty == true
                    ? tool!.description
                    : published.description,
                tool?.tags ?? const [],
                true,
                published.requiresHost,
              ),
            );
          }
        } else {
          for (final tool in byId.values) {
            entries.add(
              _Entry(
                tool.id,
                tool.toolkit,
                tool.label,
                tool.description,
                tool.tags,
                desktopIds.contains(tool.id),
                false,
              ),
            );
          }
        }
        final groups = <String, String>{};
        final groupTranslations = <String, Map<LocaleDto, String>>{};
        final projected = <_ProjectedEntry>[];
        for (final entry in entries) {
          final toolkitNames = groupTranslations.putIfAbsent(
            entry.toolkit,
            () => {
              for (final lang in LocaleDto.values)
                lang: tr('toolkit.${entry.toolkit}.label', entry.toolkit, lang),
            },
          );
          groups[entry.toolkit] = toolkitNames[locale]!;
          final tool = byId[entry.id];
          final labels = {
            for (final lang in LocaleDto.values)
              lang: tool == null
                  ? tr('tool.${entry.id}.label', entry.label, lang)
                  : toolMetadataForLocale(
                      tool,
                      lang,
                      translate,
                      key: 'label',
                      fallback: entry.label,
                    ),
          };
          final descriptions = {
            for (final lang in LocaleDto.values)
              lang: tool == null
                  ? tr('tool.${entry.id}.description', entry.description, lang)
                  : toolMetadataForLocale(
                      tool,
                      lang,
                      translate,
                      key: 'description',
                      fallback: entry.description,
                    ),
          };
          final names = [entry.id, entry.label, ...labels.values];
          final other = [
            entry.toolkit,
            entry.description,
            ...entry.tags,
            ...toolkitNames.values,
            ...descriptions.values,
          ];
          projected.add(
            _ProjectedEntry(
              entry,
              labels[locale]!,
              descriptions[locale]!,
              names.map((s) => s.toLowerCase()).toList(),
              other.map((s) => s.toLowerCase()).toList(),
            ),
          );
        }
        return (entries: projected, groups: groups);
      });
    });

typedef _Category = ({String id, String label, int count});

const _directorySplitWidth = 920.0;
const _directoryRailWidth = 224.0;

class _ToolDirectoryPageState extends ConsumerState<ToolDirectoryPage> {
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  String? _toolkit;
  bool _pinning = false;
  bool _opening = false;
  ({String message, PinKey? pin})? _pinFeedback;

  Future<void> _open(_Entry entry) async {
    if (_opening) return;
    _opening = true;
    try {
      await widget.onOpenTool(entry.id);
    } finally {
      _opening = false;
    }
  }

  final _groupFocus = <String?, FocusNode>{};
  final _categoryScroll = ScrollController();
  final _resultScroll = ScrollController();

  void _selectToolkit(String? id) {
    if (_toolkit == id) return;
    setState(() {
      _toolkit = id;
      _pinFeedback = null;
    });
  }

  void _queryChanged(String _) {
    if (_resultScroll.hasClients) _resultScroll.jumpTo(0);
    setState(() => _pinFeedback = null);
  }

  void _backToGroups() {
    final previous = _toolkit;
    _selectToolkit(null);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _groupFocus[previous]?.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _categoryScroll.dispose();
    _resultScroll.dispose();
    for (final node in _groupFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _pin(_ProjectedEntry projection, String? boardTitle) async {
    final entry = projection.entry;
    final board = ref.read(currentBoardKeyProvider);
    if (_pinning) return;
    if (board == null) {
      setState(() {
        _pinFeedback = (
          message: tRead(ref, 'modal.pin.no_active_board'),
          pin: null,
        );
      });
      return;
    }
    setState(() {
      _pinning = true;
      _pinFeedback = null;
    });
    final query = _query.text;
    final toolkit = _toolkit;
    final pin = await ref
        .read(pegboardMutationsProvider)
        .add(board, ToolId.parse(entry.id));
    if (!mounted) return;
    final message = pin == null
        ? tRead(ref, 'modal.pin.failed_generic')
        : tRead(ref, 'directory.pinned', {
            'tool': projection.label,
            'board': boardTitle ?? board.value,
          });
    setState(() {
      _pinning = false;
      if (_query.text == query && _toolkit == toolkit) {
        _pinFeedback = (
          message: message,
          pin: pin == null ? null : (board, pin),
        );
      }
    });
  }

  Widget _groupRow(_Category category) => ListTile(
    focusNode: _groupFocus.putIfAbsent(category.id, FocusNode.new),
    leading: Icon(toolkitIcon(category.id), size: 20),
    title: Text(
      category.label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleMedium,
    ),
    subtitle: Text(
      t(ref, 'directory.tools_count', {'count': '${category.count}'}),
    ),
    trailing: const Icon(Icons.chevron_right, size: 20),
    onTap: () => _selectToolkit(category.id),
  );

  Widget _categoryRail(List<_Category> categories, int total) {
    return SizedBox(
      key: const Key('directory-category-rail'),
      width: _directoryRailWidth,
      child: Material(
        color: context.upeg.header,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 16, 8),
              child: Semantics(
                header: true,
                child: Text(
                  t(ref, 'directory.categories'),
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(color: context.upeg.fg2),
                ),
              ),
            ),
            Expanded(
              child: Scrollbar(
                controller: _categoryScroll,
                child: ListView.builder(
                  controller: _categoryScroll,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: categories.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _railOption(
                        id: null,
                        label: t(ref, 'directory.title'),
                        count: total,
                        icon: Icons.apps_outlined,
                      );
                    }
                    final category = categories[index - 1];
                    return _railOption(
                      id: category.id,
                      label: category.label,
                      count: category.count,
                      icon: toolkitIcon(category.id),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _railOption({
    required String? id,
    required String label,
    required int count,
    required IconData icon,
  }) {
    final selected = _toolkit == id;
    final ink = selected ? context.upeg.activeFg : context.upeg.fg2;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected,
        child: ListTile(
          key: id == null
              ? const Key('directory-all-categories')
              : ValueKey('directory-category-$id'),
          focusNode: _groupFocus.putIfAbsent(id, FocusNode.new),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          leading: Icon(icon, size: 18, color: ink),
          minLeadingWidth: 18,
          minTileHeight: 42,
          dense: true,
          horizontalTitleGap: 10,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          title: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: ink,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          trailing: Text(
            '$count',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: ink),
          ),
          selected: selected,
          selectedTileColor: context.upeg.activeBg,
          focusColor: context.upeg.focusRing.withValues(alpha: .12),
          hoverColor: context.upeg.activeBg.withValues(alpha: .65),
          onTap: () => _selectToolkit(id),
        ),
      ),
    );
  }

  Widget _toolRow(
    _ProjectedEntry projection,
    String? boardTitle, {
    required bool showPinLabel,
  }) {
    final entry = projection.entry;
    final tokens = context.upeg;
    final hint = !entry.available
        ? t(ref, 'directory.unavailable')
        : entry.requiresHost
        ? t(ref, 'directory.requires_host')
        : null;
    final pinLabel = boardTitle == null
        ? t(ref, 'directory.pin')
        : t(ref, 'directory.pin_named', {
            'tool': projection.label,
            'board': boardTitle,
          });
    final onPin = entry.available && !_pinning
        ? () => _pin(projection, boardTitle)
        : null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              child: ListTile(
                key: ValueKey('directory-open-${entry.id}'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                leading: Icon(toolkitIcon(entry.toolkit), size: 20),
                title: Text(
                  projection.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                subtitle:
                    projection.description.isEmpty &&
                        hint == null &&
                        showPinLabel
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (projection.description.isNotEmpty)
                            Text(
                              projection.description,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: entry.available
                                    ? tokens.fg2
                                    : tokens.fg3,
                              ),
                            ),
                          if (hint != null)
                            Text(hint, style: TextStyle(color: tokens.fg2)),
                          if (entry.available && !showPinLabel)
                            const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: ToolOpenLabel(),
                            ),
                        ],
                      ),
                trailing: entry.available && showPinLabel
                    ? const ToolOpenLabel()
                    : null,
                enabled: entry.available,
                onTap: entry.available ? () => _open(entry) : null,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: showPinLabel
                ? Tooltip(
                    message: pinLabel,
                    excludeFromSemantics: true,
                    child: OutlinedButton.icon(
                      key: ValueKey('directory-pin-${entry.id}'),
                      onPressed: onPin,
                      icon: const Icon(Icons.push_pin_outlined, size: 18),
                      label: Text(
                        t(ref, 'directory.pin_short'),
                        semanticsLabel: pinLabel,
                      ),
                    ),
                  )
                : IconButton(
                    key: ValueKey('directory-pin-${entry.id}'),
                    tooltip: pinLabel,
                    icon: const Icon(Icons.push_pin_outlined, size: 20),
                    onPressed: onPin,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _compactGroups(List<_Category> categories) {
    final tokens = context.upeg;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScaler = MediaQuery.textScalerOf(context);
          if (constraints.maxWidth >= 40 * textScaler.scale(14)) {
            return GridView.builder(
              key: const PageStorageKey('directory-group-grid'),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: 28 + textScaler.scale(54),
                mainAxisSpacing: 6,
                crossAxisSpacing: 10,
              ),
              itemCount: categories.length,
              itemBuilder: (context, index) => Material(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(8),
                child: _groupRow(categories[index]),
              ),
            );
          }
          return Material(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ListView.separated(
              key: const PageStorageKey('directory-group-list'),
              itemCount: categories.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: tokens.lineSoft),
              itemBuilder: (context, index) => _groupRow(categories[index]),
            ),
          );
        },
      ),
    );
  }

  Widget _toolResults(
    List<_ProjectedEntry> matches,
    String? boardTitle, {
    required bool wide,
  }) {
    if (matches.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(t(ref, 'directory.empty')),
        ),
      );
    }
    final tokens = context.upeg;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Material(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: ListView.separated(
          key: PageStorageKey('directory-${_toolkit ?? "search"}'),
          controller: _resultScroll,
          itemCount: matches.length,
          separatorBuilder: (_, _) =>
              Divider(height: 1, color: tokens.lineSoft),
          itemBuilder: (context, index) =>
              _toolRow(matches[index], boardTitle, showPinLabel: wide),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tools = ref.watch(_directoryProvider);
    final tokens = context.upeg;
    final boardTitle = ref.watch(currentBoardTitleProvider);
    return PopScope(
      canPop: _toolkit == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _toolkit != null) _backToGroups();
      },
      child: Focus(
        onKeyEvent: (node, event) {
          if (primaryFocusHasActiveTextComposition()) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            if (_toolkit != null) {
              _backToGroups();
            } else {
              Navigator.of(context).maybePop();
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          backgroundColor: tokens.bg,
          appBar: AppBar(
            backgroundColor: tokens.surface,
            surfaceTintColor: Colors.transparent,
            shape: Border(bottom: BorderSide(color: tokens.lineSoft)),
            leading: IconButton(
              tooltip: _toolkit == null
                  ? t(ref, 'directory.close')
                  : t(ref, 'directory.back'),
              icon: Icon(_toolkit == null ? Icons.close : Icons.arrow_back),
              onPressed: () {
                if (_toolkit != null) {
                  _backToGroups();
                } else {
                  Navigator.of(context).pop();
                }
              },
            ),
            title: Semantics(
              header: true,
              child: Text(
                t(ref, 'directory.title'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= _directorySplitWidth;
              return tools.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, stack) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      t(ref, 'common.search_failed', {'msg': '$error'}),
                      style: TextStyle(color: tokens.warn),
                    ),
                  ),
                ),
                data: (catalog) {
                  final entries = catalog.entries;
                  String toolkitName(String id) => catalog.groups[id] ?? id;
                  final query = _query.text.trim().toLowerCase();
                  final ranked = <(_ProjectedEntry, int)>[];
                  final groups = <String, int>{};
                  for (final entry in entries) {
                    groups.update(
                      entry.entry.toolkit,
                      (n) => n + 1,
                      ifAbsent: () => 1,
                    );
                    if (_toolkit != null && entry.entry.toolkit != _toolkit) {
                      continue;
                    }
                    final score = query.isEmpty
                        ? 1
                        : entry.names.any((s) => s.contains(query))
                        ? 3
                        : entry.other.any((s) => s.contains(query))
                        ? 2
                        : 0;
                    if (score > 0) ranked.add((entry, score));
                  }
                  ranked.sort((a, b) {
                    if (wide &&
                        query.isEmpty &&
                        a.$1.entry.available != b.$1.entry.available) {
                      return a.$1.entry.available ? -1 : 1;
                    }
                    final rank = b.$2.compareTo(a.$2);
                    return rank != 0 ? rank : a.$1.label.compareTo(b.$1.label);
                  });
                  final matches = ranked.map((e) => e.$1).toList();
                  final categories = [
                    for (final group in groups.entries)
                      (
                        id: group.key,
                        label: toolkitName(group.key),
                        count: group.value,
                      ),
                  ]..sort((a, b) => a.label.compareTo(b.label));
                  if (_toolkit != null && !groups.containsKey(_toolkit)) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          _toolkit != null &&
                          !groups.containsKey(_toolkit)) {
                        _backToGroups();
                      }
                    });
                  }
                  final browseGroups =
                      !wide && _toolkit == null && query.isEmpty;
                  final results = Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [
                            ToolSearchField(
                              controller: _query,
                              focusNode: _searchFocus,
                              onChanged: _queryChanged,
                              labelText: t(ref, 'directory.search'),
                            ),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 6,
                              children: [
                                if (browseGroups || _toolkit != null)
                                  Semantics(
                                    header: true,
                                    child: Text(
                                      _toolkit == null
                                          ? t(ref, 'directory.categories')
                                          : toolkitName(_toolkit!),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                  ),
                                Text(
                                  t(ref, 'directory.tools_count', {
                                    'count':
                                        '${browseGroups ? entries.length : matches.length}',
                                  }),
                                  style: TextStyle(color: tokens.fg2),
                                ),
                                if (boardTitle != null)
                                  Text(
                                    t(ref, 'directory.pin_destination', {
                                      'board': boardTitle,
                                    }),
                                    style: TextStyle(color: tokens.fg2),
                                  ),
                              ],
                            ),
                            if (_pinFeedback case final feedback?)
                              Semantics(
                                liveRegion: true,
                                child: Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  children: [
                                    Text(
                                      feedback.message,
                                      style: TextStyle(
                                        color: feedback.pin == null
                                            ? tokens.warn
                                            : tokens.fg2,
                                      ),
                                    ),
                                    if (feedback.pin case final pin?
                                        when widget.onRevealPin != null)
                                      TextButton(
                                        onPressed: () {
                                          Navigator.of(context).pop();
                                          widget.onRevealPin!(pin);
                                        },
                                        child: Text(
                                          t(ref, 'directory.show_pin'),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: browseGroups
                            ? _compactGroups(categories)
                            : _toolResults(matches, boardTitle, wide: wide),
                      ),
                    ],
                  );
                  final main = Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: wide ? 1040 : 880),
                      child: results,
                    ),
                  );
                  if (!wide) return main;
                  return Row(
                    children: [
                      _categoryRail(categories, entries.length),
                      Expanded(child: main),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
