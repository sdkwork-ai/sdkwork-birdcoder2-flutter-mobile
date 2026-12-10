// 我的: the account and balance, the app's appearance and preferences, the
// on-device engine's room, this phone, and what this build is — the four-tab
// phone interface's own profile shelf (设置 keeps every page in one place).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import '../../l10n/l10n.dart';
import '../../runtime/local_footprint.dart' show localFootprintProvider;
import '../../remote/iam/iam_auth_gate.dart' show iamAuthControllerProvider;
import '../../state/account_state.dart';
import '../../state/android_features.dart' show operatingSystemProvider;
import '../../state/appearance_state.dart';
import '../../state/balance_state.dart';
import '../../state/hosts_state.dart';
import '../../state/update_state.dart';
import '../../ui_config/ui_config.dart' show uiThemeModeProvider;
import '../account/account_page.dart';
import '../chat/balance_widgets.dart' show formatMoney;
import '../common/app_dialog.dart';
import '../engine/engine_screen.dart';
import '../phone/phone_control_screen.dart';
import '../phone/system_actions_page.dart';
import '../settings/about_page.dart';
import '../settings/appearance/appearance_page.dart';
import '../settings/personalization_page.dart';
import '../settings/settings_screen.dart' show SettingsHues, SettingsOverview, SettingsScreen;
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../update/update_tiles.dart' show UpdateBadge;

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _signOut(
    BuildContext context,
    IamFlutterMobileAuthController controller,
  ) async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.iamSignOutTitle),
        content: Text(l10n.iamSignOutBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonSignOut)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await controller.signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final account = ref.watch(accountProvider);
    final balance = ref.watch(balanceProvider);
    final wallets = ref.watch(accountWalletBalanceProvider);
    final money = account.signedIn && wallets != null ? balanceFromAccount(wallets) : balance.balance;
    final update = ref.watch(appUpdateProvider);
    final footprint = ref.watch(localFootprintProvider).value;
    final hosts = ref.watch(hostsProvider.select((s) => s.ssh.length));
    final accent = ref.watch(accentProvider);
    final themeMode = switch (ref.watch(uiThemeModeProvider.select((s) => s.value))) {
      ThemeMode.light => l10n.commonLight,
      ThemeMode.dark => l10n.commonDark,
      ThemeMode.system => l10n.commonFollowSystem,
    };
    final system = ref.watch(operatingSystemProvider);
    final phones = system == 'android' || system == 'ios';
    final freeGb = footprint?.freeStorageMb == null ? null : (footprint!.freeStorageMb! / 1024).round();
    final iam = ref.watch(iamAuthControllerProvider);

    return AppPage.list(
      title: l10n.tabProfile,
      leading: const SizedBox(width: 44),
      children: [
        const SettingsOverview(),
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.account,
              tint: SettingsHues.ai,
              title: l10n.profileBalance,
              subtitle: l10n.profileBalanceHint,
              value: money == null ? null : Text(formatMoney(money)),
              onTap: () => _push(context, const AccountPage()),
            ),
          ],
        ),
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.theme,
              tint: SettingsHues.appearance,
              title: l10n.profileTheme,
              value: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AccentDot(color: accent.seedFor(Theme.of(context).brightness), size: 10),
                  const SizedBox(width: 6),
                  Text('${accent.label} · $themeMode'),
                ],
              ),
              onTap: () => _push(context, const AppearancePage()),
            ),
            SettingsTile(
              icon: AppIcons.profile,
              tint: SettingsHues.appearance,
              title: l10n.profilePreferences,
              onTap: () => _push(context, const PersonalizationPage()),
            ),
          ],
        ),
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: SettingsHues.general,
              title: l10n.profileStorage,
              subtitle: l10n.profileStorageHint,
              value: freeGb == null ? null : Text(l10n.profileStorageFree(freeGb)),
              onTap: () => _push(context, const EngineScreen()),
            ),
            SettingsTile(
              icon: AppIcons.phoneControl,
              tint: SettingsHues.general,
              title: l10n.profileDevices,
              value: Text(l10n.hubValueHosts(hosts + 1)),
              onTap: () => _push(context, phones ? const PhoneControlScreen() : const SystemActionsPage()),
            ),
          ],
        ),
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.info,
              tint: SettingsHues.help,
              title: l10n.hubAbout,
              value: update.hasUpdate && !update.isSkipped ? UpdateBadge(l10n.hubAboutNewVersion) : null,
              onTap: () => _push(context, const AboutPage()),
            ),
            SettingsTile(
              icon: AppIcons.download,
              tint: SettingsHues.help,
              title: l10n.profileVersion,
              value: Text(update.current.name, style: AppType.tabular(Theme.of(context).textTheme.bodyMedium!)),
              onTap: () => _push(context, const AboutPage()),
            ),
          ],
        ),
        SettingsSection(
          children: [
            SettingsTile(
              icon: AppIcons.configure,
              tint: SettingsHues.help,
              title: l10n.catalogAllSettings,
              onTap: () => _push(context, const SettingsScreen()),
            ),
          ],
        ),
        if (iam != null)
          SettingsSection(
            children: [
              SettingsTile(
                key: const ValueKey('profile-sign-out'),
                icon: AppIcons.logout,
                tint: SettingsHues.help,
                danger: true,
                title: l10n.commonSignOut,
                onTap: () => _signOut(context, iam),
              ),
            ],
          ),
      ],
    );
  }
}
