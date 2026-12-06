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

class ToolDirectoryPage extends ConsumerStatefulWidget {
  const ToolDirectoryPage({required this.onOpenTool, super.key});

  final Future<void> Function(String toolId) onOpenTool;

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

class _ToolDirectoryPageState extends ConsumerState<ToolDirectoryPage> {
  final _query = TextEditingController();
  String? _toolkit;
  bool _pinning = false;
  bool _opening = false;

  Future<void> _open(_Entry entry) async {
    if (_opening) return;
    _opening = true;
    try {
      await widget.onOpenTool(entry.id);
    } finally {
      _opening = false;
    }
  }

  final _groupFocus = <String, FocusNode>{};

  void _backToGroups() {
    final previous = _toolkit;
    setState(() => _toolkit = null);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _groupFocus[previous]?.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _query.dispose();
    for (final node in _groupFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<void> _pin(_Entry entry) async {
    final board = ref.read(currentBoardKeyProvider);
    if (_pinning) return;
    if (board == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tRead(ref, 'modal.pin.no_active_board'))),
      );
      return;
    }
    setState(() => _pinning = true);
    final pin = await ref
        .read(pegboardMutationsProvider)
        .add(board, ToolId.parse(entry.id));
    if (!mounted) return;
    setState(() => _pinning = false);
    final message = pin == null
        ? tRead(ref, 'modal.pin.failed_generic')
        : tRead(ref, 'modal.pin.success', {
            'tool_id': entry.id,
            'board': board.value,
          });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _groupRow(String id, String name, int count) => ListTile(
    focusNode: _groupFocus.putIfAbsent(id, FocusNode.new),
    title: Text(name),
    subtitle: Text(t(ref, 'directory.tools_count', {'count': '$count'})),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => setState(() => _toolkit = id),
  );

  Widget _toolRow(_ProjectedEntry projection) {
    final entry = projection.entry;
    final hint = !entry.available
        ? t(ref, 'directory.unavailable')
        : entry.requiresHost
        ? t(ref, 'directory.requires_host')
        : null;
    return ListTile(
      title: Text(projection.label),
      subtitle: Text(
        [projection.description, ?hint].where((s) => s.isNotEmpty).join('\n'),
      ),
      isThreeLine: hint != null,
      enabled: entry.available,
      onTap: entry.available ? () => _open(entry) : null,
      trailing: IconButton(
        tooltip: t(ref, 'directory.pin'),
        icon: const Icon(Icons.add),
        onPressed: entry.available && !_pinning ? () => _pin(entry) : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tools = ref.watch(_directoryProvider);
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
          appBar: AppBar(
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
            title: Text(t(ref, 'directory.title')),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: tools.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, stack) => Center(child: Text(error.toString())),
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
                    final rank = b.$2.compareTo(a.$2);
                    return rank != 0 ? rank : a.$1.label.compareTo(b.$1.label);
                  });
                  final matches = ranked.map((e) => e.$1).toList();
                  final groupIds = groups.keys.toList()
                    ..sort((a, b) => toolkitName(a).compareTo(toolkitName(b)));
                  if (_toolkit != null && !groups.containsKey(_toolkit)) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          _toolkit != null &&
                          !groups.containsKey(_toolkit)) {
                        _backToGroups();
                      }
                    });
                  }
                  final browseGroups = _toolkit == null && query.isEmpty;
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: TextField(
                          controller: _query,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            labelText: t(ref, 'directory.search'),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            t(ref, 'directory.tools_count', {
                              'count':
                                  '${browseGroups ? entries.length : matches.length}',
                            }),
                          ),
                        ),
                      ),
                      if (_toolkit != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              toolkitName(_toolkit!),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                        ),
                      Expanded(
                        child: browseGroups
                            ? LayoutBuilder(
                                builder: (context, constraints) => GridView.builder(
                                  key: const PageStorageKey('directory-groups'),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount:
                                            constraints.maxWidth >= 700
                                            ? 3
                                            : constraints.maxWidth >= 480
                                            ? 2
                                            : 1,
                                        mainAxisExtent: 76,
                                      ),
                                  itemCount: groupIds.length,
                                  itemBuilder: (context, index) {
                                    final id = groupIds[index];
                                    return _groupRow(
                                      id,
                                      toolkitName(id),
                                      groups[id]!,
                                    );
                                  },
                                ),
                              )
                            : matches.isEmpty
                            ? Center(child: Text(t(ref, 'directory.empty')))
                            : ListView.builder(
                                key: PageStorageKey(
                                  'directory-${_toolkit ?? "search"}',
                                ),
                                itemCount: matches.length,
                                itemBuilder: (context, index) {
                                  return _toolRow(matches[index]);
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
