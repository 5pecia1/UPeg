/// Tag chip row between BoardTabs and BoardCanvas.
///
/// Frequently used board tags stay visible on wide surfaces; the rest
/// are one menu away. Narrow surfaces show only Filter and the active tag.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/keyboard/filter_bar_navigation.dart';
import 'package:upeg/src/state/current_board_provider.dart';
import 'package:upeg/src/state/tag_provider.dart';
import 'package:upeg/src/theme/upeg_theme.dart';
import 'package:upeg/src/widgets/control_focus_ring.dart';

/// Fixed height of the tag chip row (px).
const double kTagChipRowHeight = 34;

class TagChipRow extends ConsumerWidget {
  const TagChipRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final boardKey = ref.watch(currentBoardKeyProvider);
    final tagCounts = ref.watch(boardTagCountsProvider(boardKey));
    final tags = [for (final entry in tagCounts) entry.tag];
    final selected = ref.watch(selectedTagProvider);
    return Focus(
      skipTraversal: true,
      onKeyEvent: (node, event) {
        // Let the focused chip or menu button activate through Flutter's
        // normal keyboard shortcuts rather than consuming Enter here.
        if (!node.hasPrimaryFocus &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          return KeyEventResult.ignored;
        }
        return handleFilterBarKey<TagSelection>(
          ref,
          event,
          items: tags,
          currentIndex: tags.indexOf(selected),
          onSelect: (tag) =>
              ref.read(selectedTagProvider.notifier).setSelection(tag),
        );
      },
      child: Container(
        key: const Key('tag-chip-row'),
        height: kTagChipRowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: tokens.bg,
          border: Border(bottom: BorderSide(color: tokens.lineSoft)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 480;
            final sorted =
                tagCounts.where((entry) => entry.tag is! TagAll).toList()
                  ..sort((a, b) => b.count.compareTo(a.count));
            final featured = <TagSelection>{
              const TagAll(),
              ...sorted.take(3).map((entry) => entry.tag),
            };
            final primary = tagCounts.where(
              (entry) => featured.contains(entry.tag) || entry.tag == selected,
            );
            final overflow = tagCounts.where(
              (entry) => !featured.contains(entry.tag),
            );
            final menuEntries = compact ? tagCounts : overflow;
            return Row(
              children: [
                if (!compact)
                  Text(
                    'TAGS',
                    style: TextStyle(
                      fontFamily: upegMonoFontFamily,
                      fontFamilyFallback: upegMonoFontFamilyFallback,
                      fontSize: 10,
                      letterSpacing: 0.6,
                      color: tokens.fg3,
                    ),
                  ),
                if (!compact) const SizedBox(width: 10),
                if (compact || overflow.isNotEmpty)
                  ControlFocusRing(
                    child: PopupMenuButton<TagSelection>(
                      key: const Key('tag-filter-menu'),
                      tooltip: t(ref, 'tags.filter'),
                      onSelected: (tag) => ref
                          .read(selectedTagProvider.notifier)
                          .setSelection(tag),
                      itemBuilder: (context) => [
                        for (final entry in menuEntries)
                          CheckedPopupMenuItem(
                            key: ValueKey('tag-menu-${entry.tag.frbValue}'),
                            value: entry.tag,
                            checked: entry.tag == selected,
                            child: Text('${entry.tag.frbValue} ${entry.count}'),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.filter_list, size: 16),
                            const SizedBox(width: 4),
                            Text(t(ref, compact ? 'tags.filter' : 'tags.more')),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (compact || overflow.isNotEmpty) const SizedBox(width: 6),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final entry in primary.where(
                          (entry) =>
                              !compact ||
                              (selected is! TagAll && entry.tag == selected),
                        )) ...[
                          _TagChip(
                            key: Key('tag-chip-${entry.tag.frbValue}'),
                            label: '${entry.tag.frbValue} ${entry.count}',
                            selected: entry.tag == selected,
                            onTap: () => ref
                                .read(selectedTagProvider.notifier)
                                .setSelection(entry.tag),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (compact && selected is! TagAll)
                          TextButton(
                            key: const Key('tag-filter-clear'),
                            onPressed: () =>
                                ref.read(selectedTagProvider.notifier).clear(),
                            child: Text(t(ref, 'tags.clear')),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Size of the check glyph marking the selected chip.
const double _selectedCheckIconSize = 10;

/// Test hook: the non-colour "selected" cue on the active tag chip.
const Key tagChipCheckIconKey = Key('tag-chip-check-icon');

class _TagChip extends StatefulWidget {
  const _TagChip({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TagChip> createState() => _TagChipState();
}

class _TagChipState extends State<_TagChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.upeg;
    final borderColor = widget.selected ? tokens.accent : tokens.line;
    final fgColor = widget.selected ? tokens.accent : tokens.fg2;
    // `selected:` mirrors the visual state into the semantics tree, and
    // the check icon is the non-colour cue — selection must not be
    // communicated by hue alone (WCAG 1.4.1).
    return Semantics(
      button: true,
      selected: widget.selected,
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (value) => setState(() => _focused = value),
        focusColor: tokens.focusRing.withValues(alpha: 0.30),
        borderRadius: BorderRadius.circular(UpegSizing.radius1),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            border: Border.all(
              color: _focused ? tokens.focusRing : borderColor,
              width: _focused ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(UpegSizing.radius1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.selected) ...[
                Icon(
                  Icons.check,
                  key: tagChipCheckIconKey,
                  size: _selectedCheckIconSize,
                  color: fgColor,
                ),
                const SizedBox(width: 3),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  fontFamily: upegMonoFontFamily,
                  fontFamilyFallback: upegMonoFontFamilyFallback,
                  fontSize: 11,
                  color: fgColor,
                  height: 1.0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
