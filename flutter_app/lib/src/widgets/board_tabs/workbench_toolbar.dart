import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/state/app_state.dart';
import 'package:upeg/src/state/board_edit_mode.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/board_tabs/workbench_insets.dart';
import 'package:upeg/src/widgets/tag_chips.dart';
import 'package:upeg/src/widgets/workbench_theme_picker.dart';

class WorkbenchToolbar extends ConsumerStatefulWidget {
  const WorkbenchToolbar({super.key});

  @override
  ConsumerState<WorkbenchToolbar> createState() => _WorkbenchToolbarState();
}

class _WorkbenchToolbarState extends ConsumerState<WorkbenchToolbar> {
  bool _filtersOpen = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final selected = ref.watch(selectedTagProvider);
    final board = ref.watch(currentBoardKeyProvider);
    final editing = ref.watch(boardArrangingProvider(board));
    final title = ref.watch(currentBoardTitleProvider);
    final filtered = selected is! TagAll;
    final count = board == null
        ? null
        : ref
              .watch(
                layoutProvider(LayoutQuery(boardKey: board, tag: selected)),
              )
              .value
              ?.placements
              .length;
    final summary = count == null
        ? null
        : t(ref, filtered ? 'workbench.filtered' : 'workbench.pins', {
            'count': '$count',
            if (filtered) 'tag': selected.frbValue,
          });
    final label = t(ref, editing ? 'workbench.done' : 'desktop.tab.edit');
    final filterLabel = t(ref, 'tags.filter');
    return LayoutBuilder(
      builder: (context, box) {
        final inset = workbenchInset(box.maxWidth);
        final width = box.maxWidth - 2 * inset;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final narrow = width < 548;
        final short = MediaQuery.sizeOf(context).height < 460;
        final compact = width < 960 || scale > 1.1;
        final reduce = width < 424 || scale > 1.25 && width < 620;
        final iconOnly = width < 335 || scale > 1.2 && width < 520;
        final showCount =
            summary != null && (width >= 460 || scale < 1.2 && width > 300);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: SizedBox(
                height: short
                    ? 48
                    : narrow
                    ? 60
                    : 71,
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          if (title != null)
                            Flexible(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: narrow ? 22 : 28,
                                    height: 1.2,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -.7,
                                    color: tokens.fg,
                                  ),
                                ),
                              ),
                            ),
                          if (showCount) ...[
                            SizedBox(width: narrow ? 6 : 14),
                            Flexible(
                              child: Text(
                                summary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: narrow ? 12 : 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.fg3,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(width: narrow ? 4 : 12),
                    WorkbenchThemePicker(
                      key: const Key('workbench-palette'),
                      compact: compact,
                    ),
                    if (!narrow) ...[
                      const SizedBox(width: 12),
                      SizedBox(
                        height: 20,
                        child: VerticalDivider(width: 1, color: tokens.line),
                      ),
                      const SizedBox(width: 10),
                    ],
                    _ToolbarButton(
                      key: const Key('workbench-filter'),
                      active: _filtersOpen || filtered,
                      label: filterLabel,
                      icon: filtered
                          ? Icons.filter_alt_rounded
                          : Icons.tune_rounded,
                      iconOnly: reduce,
                      onPressed: () =>
                          setState(() => _filtersOpen = !_filtersOpen),
                    ),
                    _ToolbarButton(
                      key: const Key('workbench-edit'),
                      active: editing,
                      label: label,
                      icon: editing
                          ? Icons.check_rounded
                          : Icons.space_dashboard_outlined,
                      iconOnly: iconOnly,
                      onPressed: board == null
                          ? null
                          : () {
                              final controller = ref.read(
                                boardEditingProvider.notifier,
                              );
                              if (!editing) {
                                controller.toggle();
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        tRead(ref, 'workbench.edit_hint'),
                                      ),
                                      duration: const Duration(seconds: 3),
                                    ),
                                  );
                              } else {
                                controller.finish();
                                ScaffoldMessenger.of(
                                  context,
                                ).hideCurrentSnackBar();
                              }
                            },
                    ),
                  ],
                ),
              ),
            ),
            if (_filtersOpen) const TagChipRow(),
          ],
        );
      },
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.icon,
    required this.label,
    required this.iconOnly,
    required this.active,
    required this.onPressed,
    super.key,
  });
  final IconData icon;
  final String label;
  final bool iconOnly;
  final bool active;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final ink = active ? tokens.activeFg : tokens.fg2;
    return MergeSemantics(
      child: Semantics(
        selected: active,
        child: Tooltip(
          message: label,
          excludeFromSemantics: !iconOnly,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              foregroundColor: ink,
              backgroundColor: active ? tokens.surface : Colors.transparent,
              padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 9),
              visualDensity: VisualDensity.standard,
              minimumSize: const Size(44, 44),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18),
                if (!iconOnly) ...[
                  const SizedBox(width: 7),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width < 475
                          ? 90
                          : 160,
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
