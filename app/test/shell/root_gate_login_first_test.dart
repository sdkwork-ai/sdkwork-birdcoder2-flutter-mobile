// With a gate (SDKWork IAM login), the gate owns the first screen: onboarding
// pages are skipped and a confirmed session lands directly on the home shell.

import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/shell/root_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../onboarding/local_optional_support.dart';
import '../onboarding/parallel_setup_support.dart';
import '../shell/golden_harness.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpGated(WidgetTester tester, Widget Function(Widget home) gate) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        // A fresh install: welcome unseen, runtime missing, no key.
        prefs: const OnboardingPrefs(loaded: true),
        brightness: Brightness.light,
        home: RootGate(home: const Scaffold(body: Text('home')), gate: gate),
        overrides: [
          localRuntimeProvider.overrideWith(() => FakeRuntime(const LocalRuntimeState(loaded: true, status: missingStatus))),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          footprint(roomyPhone),
          ...remoteOverrides(),
        ],
      ),
    );
    await frames(tester);
  }

  testWidgets('the gate is the first screen, not onboarding', (tester) async {
    await pumpGated(tester, (home) => const Scaffold(body: Text('login')));

    expect(find.text('login'), findsOneWidget);
    expect(find.text('home'), findsNothing);
    expect(find.text('想怎么用 dsh-Go？'), findsNothing);
  });

  testWidgets('a confirmed session shows the home directly', (tester) async {
    await pumpGated(tester, (home) => home);

    expect(find.text('home'), findsOneWidget);
    expect(find.text('想怎么用 dsh-Go？'), findsNothing);
    expect(find.text('开始'), findsNothing);
  });
}
