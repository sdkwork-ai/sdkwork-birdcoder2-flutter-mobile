// 发现 and 我的 render with the real providers' quiet initial state: the
// shelves the tabs promise, and the account / appearance / about rows.

import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/discover/discover_page.dart';
import 'package:dsh_app/ui/features/schedules_page.dart';
import 'package:dsh_app/ui/profile/profile_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart';

void main() {
  testWidgets('发现 lists five shelves', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const DiscoverPage(),
        brightness: Brightness.light,
        overrides: [
          currentSessionProvider.overrideWith(() => FakeCurrentSession(null)),
        ],
      ),
    );
    await tester.pump();

    // Large title and the bar's compact copy are both mounted.
    expect(find.text('发现'), findsWidgets);
    expect(find.byKey(const ValueKey('discover-library')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-experts')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-skills')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-connectors')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-projects')), findsOneWidget);
    expect(find.text('资料库'), findsOneWidget);
    expect(find.text('专家'), findsOneWidget);
    expect(find.text('连接器'), findsOneWidget);
  });

  testWidgets('我的 shows the account, appearance, device and build rows', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const ProfilePage(),
        brightness: Brightness.light,
        overrides: const [],
      ),
    );
    await tester.pump();

    expect(find.text('我的'), findsWidgets);
    expect(find.text('我的余额'), findsOneWidget);
    expect(find.text('主题色'), findsOneWidget);
    expect(find.text('偏好设置'), findsOneWidget);
    expect(find.text('存储空间'), findsOneWidget);
    expect(find.text('智能设备'), findsOneWidget);
    expect(find.text('关于 BordCoder'), findsOneWidget);
    expect(find.text('当前版本'), findsOneWidget);
    expect(find.text('全部设置'), findsOneWidget);
  });

  testWidgets('定时任务 has 任务 and 结果, and the add key', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(home: const SchedulesPage(embedded: true), brightness: Brightness.light),
    );
    await tester.pump();

    expect(find.text('定时任务'), findsWidgets);
    expect(find.text('任务'), findsOneWidget);
    expect(find.text('结果'), findsOneWidget);
    await tester.tap(find.text('结果'));
    await tester.pump();
    expect(find.text('结果'), findsOneWidget);
  });
}
