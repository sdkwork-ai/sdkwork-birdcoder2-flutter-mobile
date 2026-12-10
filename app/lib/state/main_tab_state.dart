import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The four places the phone interface starts from: 任务, 定时任务, 发现, 我的.
///
/// The value is shared through [mainTabProvider] so a page that opens a
/// conversation (a scheduled result, a search hit) can bring 任务 back on
/// screen before it selects the session.
enum MainTab { tasks, schedules, discover, profile }

/// The tab on screen. Not persisted: every launch starts at 任务.
class MainTabController extends Notifier<MainTab> {
  @override
  MainTab build() => MainTab.tasks;

  void select(MainTab tab) => state = tab;
}

final mainTabProvider = NotifierProvider<MainTabController, MainTab>(MainTabController.new);
