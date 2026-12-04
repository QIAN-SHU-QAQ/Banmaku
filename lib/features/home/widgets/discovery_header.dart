import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/window/main_window_chrome.dart';

/// Homepage navigation shares the native title bar without consuming the hero.
class DiscoveryHeader extends StatelessWidget {
  const DiscoveryHeader({
    super.key,
    required this.onDiscover,
    required this.onLibrary,
    required this.onRefresh,
  });

  final VoidCallback onDiscover;
  final VoidCallback onLibrary;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final search = OutlinedButton.icon(
      onPressed: () => context.push('/search'),
      icon: const Icon(Icons.search_rounded, size: 19),
      label: const Text('搜索作品'),
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        backgroundColor: colors.surfaceContainerLowest,
        shape: const StadiumBorder(),
      ),
    );
    final schedule = OutlinedButton.icon(
      onPressed: () => context.push('/schedule'),
      icon: const Icon(Icons.calendar_today_outlined, size: 17),
      label: const Text('新番时间表'),
      style: OutlinedButton.styleFrom(
        backgroundColor: colors.surfaceContainerLowest,
      ),
    );
    return Material(
      color: Color.lerp(colors.surface, colors.primaryContainer, .24),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth < 880 ||
              MediaQuery.textScalerOf(context).scale(16) > 20;
          return Padding(
            padding: EdgeInsets.only(left: compact ? 16 : 24),
            child: Column(
              children: [
                SizedBox(
                  height: 66,
                  child: Row(
                    children: [
                      if (constraints.maxWidth >= 880) ...[
                        Text('Banmaku', style: theme.textTheme.titleLarge),
                        const SizedBox(width: 28),
                      ],
                      _HeaderLink(
                        label: '发现',
                        selected: true,
                        onTap: onDiscover,
                      ),
                      const SizedBox(width: 8),
                      _HeaderLink(label: '片库', onTap: onLibrary),
                      const Expanded(
                        child: DesktopDragRegion(child: SizedBox.expand()),
                      ),
                      if (!compact) ...[
                        SizedBox(
                          width: (constraints.maxWidth * .24).clamp(160, 340),
                          child: search,
                        ),
                        const SizedBox(width: 12),
                        schedule,
                        const SizedBox(width: 6),
                      ],
                      IconButton(
                        tooltip: '刷新',
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                      const DesktopWindowControls(),
                    ],
                  ),
                ),
                if (compact)
                  Padding(
                    padding: const EdgeInsets.only(right: 16, bottom: 12),
                    child: Row(
                      children: [
                        Expanded(child: search),
                        const SizedBox(width: 12),
                        schedule,
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HeaderLink extends StatelessWidget {
  const _HeaderLink({
    required this.label,
    required this.onTap,
    this.selected = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: selected ? colors.primary : colors.onSurfaceVariant,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? colors.primary : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}
