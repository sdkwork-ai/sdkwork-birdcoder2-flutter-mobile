// The phone interface's bottom navigation: 任务 / 定时任务 / 发现 / 我的.
//
// Four equal taps on one glass strip. The selected one takes the accent; the
// rest stay in the tertiary ink. It is drawn over the page (the shell keeps it
// between the chat and the drawers), so the page below reserves
// [MainTabBar.reservedHeight] at the bottom while it shows.

import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/main_tab_state.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class MainTabBar extends StatelessWidget {
  const MainTabBar({super.key, required this.tab, required this.onSelect});

  final MainTab tab;
  final ValueChanged<MainTab> onSelect;

  /// Height of the taps, above the system's bottom inset.
  static const contentHeight = 56.0;

  /// What a page under the bar leaves clear at the bottom: the taps, the air
  /// above them, and 8 between the last content and the bar.
  static const reservedHeight = contentHeight + 8;

  static String labelOf(MainTab tab, L10n l10n) => switch (tab) {
    MainTab.tasks => l10n.tabTasks,
    MainTab.schedules => l10n.tabSchedules,
    MainTab.discover => l10n.tabDiscover,
    MainTab.profile => l10n.tabProfile,
  };

  static IconData iconOf(MainTab tab) => switch (tab) {
    MainTab.tasks => AppIcons.conversations,
    MainTab.schedules => AppIcons.automation,
    MainTab.discover => AppIcons.discover,
    MainTab.profile => AppIcons.profile,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      container: true,
      role: SemanticsRole.tabBar,
      explicitChildNodes: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: BorderRadius.zero,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: contentHeight,
            child: Row(
              children: [
                for (final each in MainTab.values)
                  Expanded(
                    child: _MainTabButton(
                      tab: each,
                      label: labelOf(each, l10n),
                      selected: each == tab,
                      onTap: () => onSelect(each),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MainTabButton extends StatelessWidget {
  const _MainTabButton({required this.tab, required this.label, required this.selected, required this.onTap});

  final MainTab tab;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;
    final ink = selected ? scheme.primary : colors.textTertiary;
    final duration = AppMotion.of(context, AppMotion.quick);
    return Semantics(
      container: true,
      role: SemanticsRole.tab,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: selected ? 1.06 : 1,
              duration: duration,
              curve: AppMotion.enter,
              child: Icon(MainTabBar.iconOf(tab), size: 23, color: ink),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: duration,
              curve: AppMotion.enter,
              style: (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
                fontSize: 11,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: ink,
              ),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}
