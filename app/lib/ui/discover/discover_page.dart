// 发现: the app's shelves of things to open — 资料库 (everything the app can
// do), 专家 (Agent presets), 技能, 连接器 (plugins), 项目 (workspaces).
// A tab is the app's own root, so the page has no back button.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/sessions_state.dart';
import '../common/list_page_row.dart';
import '../features/agent_presets_page.dart';
import '../features/all_features_page.dart';
import '../features/skills_page.dart';
import '../plugins/plugins_screen.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../workspace/workspaces_page.dart';

class DiscoverPage extends ConsumerWidget {
  const DiscoverPage({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final sessionId = ref.watch(currentSessionProvider);
    return AppPage.list(
      title: l10n.tabDiscover,
      leading: const SizedBox(width: 44),
      children: [
        ListPageCard(
          children: [
            ListPageRow(
              key: const ValueKey('discover-library'),
              icon: AppIcons.allFeatures,
              title: l10n.discoverLibrary,
              subtitle: l10n.discoverLibraryHint,
              onTap: () => _push(context, const AllFeaturesPage()),
            ),
            ListPageRow(
              key: const ValueKey('discover-experts'),
              icon: AppIcons.team,
              title: l10n.discoverExperts,
              subtitle: l10n.discoverExpertsHint,
              onTap: () => _push(context, const AgentPresetsPage()),
            ),
            ListPageRow(
              key: const ValueKey('discover-skills'),
              icon: AppIcons.skill,
              title: l10n.catalogSkills,
              subtitle: l10n.discoverSkillsHint,
              onTap: () => _push(context, SkillsPage(sessionId: sessionId ?? '')),
            ),
            ListPageRow(
              key: const ValueKey('discover-connectors'),
              icon: AppIcons.plugin,
              title: l10n.discoverConnectors,
              subtitle: l10n.discoverConnectorsHint,
              onTap: () => _push(context, const PluginsScreen()),
            ),
            ListPageRow(
              key: const ValueKey('discover-projects'),
              icon: AppIcons.workspace,
              title: l10n.discoverProjects,
              subtitle: l10n.discoverProjectsHint,
              onTap: () => _push(context, const WorkspacesPage()),
            ),
          ],
        ),
      ],
    );
  }
}
