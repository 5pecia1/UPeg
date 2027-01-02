part of '../palette_overlay.dart';

class _PaletteRow extends ConsumerWidget {
  const _PaletteRow({
    required this.tokens,
    required this.hit,
    required this.highlighted,
    required this.pinHint,
    required this.pinId,
    required this.showIdentity,
    required this.boardTitle,
    required this.onHover,
    required this.onTap,
    required this.revealOnTap,
    required this.onReveal,
    required this.onPickWithPin,
    required this.onAdd,
    required this.pinPending,
    super.key,
  });

  final UpegTokens tokens;
  final PaletteHit hit;
  final bool highlighted;
  final String? pinHint;
  final PinId? pinId;
  final bool showIdentity;
  final String? boardTitle;
  final VoidCallback onHover;
  final VoidCallback onTap;
  final bool revealOnTap;
  final VoidCallback? onReveal;
  final VoidCallback onPickWithPin;
  final ValueChanged<PaletteHit> onAdd;
  final bool pinPending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = boardTitle;
    final identity = pinId == null ? hit.id : 'pin-${pinId!.value}';
    final capability = ref.watch(isWasmRuntimeProvider)
        ? ref.watch(toolCapabilityFnProvider)(hit.id)
        : null;
    final status = capability is DispatchCapabilityDto_Unsupported
        ? t(
            ref,
            ref.watch(hostAttachConfigProvider).isConfigured
                ? 'directory.host_connected'
                : 'directory.requires_host',
          )
        : null;
    final textTheme = Theme.of(context).textTheme;
    final secondary = textTheme.bodySmall?.copyWith(color: tokens.fg2);
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (!isPrimaryKeyboardShortcut(event, 'Enter')) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent && !pinPending) onPickWithPin();
          return KeyEventResult.handled;
        },
        child: Material(
          color: highlighted ? tokens.surface2 : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: highlighted ? tokens.focusRing : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  key: Key('palette-open-$identity'),
                  container: true,
                  button: true,
                  hint: revealOnTap ? t(ref, 'directory.show_pin') : null,
                  child: InkWell(
                    onTap: onTap,
                    onFocusChange: (focused) {
                      if (focused) onHover();
                    },
                    focusColor: tokens.focusRing.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            pinId == null
                                ? toolkitIcon(hit.id.split('.').first)
                                : Icons.push_pin_outlined,
                            size: 20,
                            color: tokens.fg2,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 10,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Tooltip(
                                      message: hit.id,
                                      excludeFromSemantics: showIdentity,
                                      child: Text(
                                        hit.label,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.bodyMedium?.copyWith(
                                          color: tokens.fg,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (!revealOnTap) const ToolOpenLabel(),
                                  ],
                                ),
                                if (pinHint != null)
                                  Text(pinHint!, style: secondary),
                                if (hit.description.isNotEmpty)
                                  Text(
                                    hit.description,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: secondary,
                                  ),
                                if (status != null)
                                  Text(status, style: secondary),
                                if (showIdentity)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        Flexible(
                                          flex: 2,
                                          child: KindBadge(
                                            key: Key(
                                              'palette-kind-badge-$identity',
                                            ),
                                            pinKind: hit.pinKind,
                                          ),
                                        ),
                                        if (hit.label != hit.id) ...[
                                          const SizedBox(width: 6),
                                          Expanded(
                                            flex: 4,
                                            child: Text(
                                              hit.id,
                                              overflow: TextOverflow.ellipsis,
                                              style: secondary?.copyWith(
                                                fontFamily: upegMonoFontFamily,
                                                fontFamilyFallback:
                                                    upegMonoFontFamilyFallback,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (revealOnTap)
                            Icon(
                              Icons.my_location_outlined,
                              size: 20,
                              color: tokens.fg2,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (onReveal != null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IconButton(
                    key: Key('palette-reveal-$identity'),
                    tooltip: t(ref, 'directory.show_pin'),
                    onPressed: onReveal,
                    icon: const Icon(Icons.my_location_outlined, size: 20),
                  ),
                ),
              if (board != null && !revealOnTap)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Tooltip(
                    message: t(ref, 'directory.pin_target', {'board': board}),
                    excludeFromSemantics: true,
                    child: TextButton(
                      key: Key('palette-add-$identity'),
                      onPressed: pinPending ? null : () => onAdd(hit),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.standard,
                      ),
                      child: Text(
                        t(ref, 'directory.pin_short'),
                        semanticsLabel: t(ref, 'directory.pin_named', {
                          'tool': hit.label,
                          'board': board,
                        }),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
