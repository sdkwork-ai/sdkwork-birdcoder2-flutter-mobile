// The phone interface's bottom tabs: four taps, the pages they show, the room
// they take at the bottom, and the way back.

import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/main_tab_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_harness.dart';

Widget _shell({String? session}) {
  return goldenApp(
    home: HomeShell(
      chatBuilder: (_) => Builder(
        builder: (context) => Text('chat-bottom:${MediaQuery.paddingOf(context).bottom.round()}'),
      ),
      tabs: const [Text('定时任务页'), Text('发现页'), Text('我的页')],
    ),
    brightness: Brightness.light,
    overrides: [
      localRuntimeProvider.overrideWith(
        () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
      ),
      settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
      sessionsProvider.overrideWith(() => FakeSessions(const [])),
      currentSessionProvider.overrideWith(() => FakeCurrentSession(session)),
    ],
  );
}

Finder _tab(String label) =>
    find.descendant(of: find.byType(MainTabBar), matching: find.text(label));

void main() {
  testWidgets('four tabs sit at the bottom, 任务 first', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(_shell());
    await tester.pump();

    expect(find.byType(MainTabBar), findsOneWidget);
    expect(_tab('任务'), findsOneWidget);
    expect(_tab('定时任务'), findsOneWidget);
    expect(_tab('发现'), findsOneWidget);
    expect(_tab('我的'), findsOneWidget);
    // The bar is the screen's bottom edge, its taps 56 above the system inset.
    final bar = tester.getRect(find.byType(MainTabBar));
    expect(bar.bottom, closeTo(844, 0.01));
    expect(bar.height, closeTo(MainTabBar.contentHeight + 24, 0.01));
    // 任务 is what launchers start on; the chat lets the bar's room show.
    expect(find.text('chat-bottom:88'), findsOneWidget);
    expect(find.text('发现页'), findsNothing);
  });

  testWidgets('a tab shows its page; back returns to 任务', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(_shell());
    await tester.pump();

    await tester.tap(_tab('发现'));
    await tester.pump();
    expect(find.text('发现页'), findsOneWidget);
    expect(find.text('chat-bottom:88'), findsNothing);

    await tester.tap(_tab('我的'));
    await tester.pump();
    expect(find.text('我的页'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('我的页'), findsNothing);
    expect(find.text('chat-bottom:88'), findsOneWidget);
  });

  testWidgets('a conversation takes the bar away', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(_shell(session: 's1'));
    await tester.pump();

    expect(find.byType(MainTabBar), findsNothing);
    expect(find.text('chat-bottom:24'), findsOneWidget);
  });

  testWidgets('a wide window keeps the rail and has no bottom bar', (tester) async {
    usePhoneSurface(tester);
    tester.view.physicalSize = const Size(2000, 1600);
    await tester.pumpWidget(_shell());
    await tester.pump();

    expect(find.byType(MainTabBar), findsNothing);
  });

}
