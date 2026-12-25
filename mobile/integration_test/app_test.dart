// Device walkthrough on a simulator: onboarding -> home -> training (replayed squat) -> summary.
// Run: flutter drive --driver=test_driver/integration_test.dart \
//        --target=integration_test/app_test.dart --dart-define=REPLAY=squat -d <device>
import 'package:flutter/widgets.dart' show Key, Scrollable;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pocketcoach/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('walkthrough', (t) async {
    SharedPreferences.setMockInitialValues({});
    app.main();
    await t.pumpAndSettle(const Duration(seconds: 1));
    await binding.convertFlutterSurfaceToImage();
    await t.pumpAndSettle();
    await binding.takeScreenshot('01_onboarding_sport');

    await t.tap(find.text('GYM'));
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    await t.tap(find.text('Intermediate'));
    await t.pumpAndSettle();
    await binding.takeScreenshot('02_onboarding_level');
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    await binding.takeScreenshot('03_onboarding_setup');
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    await binding.takeScreenshot('04_home');

    await t.tap(find.text('Start training'));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await binding.takeScreenshot('05_training');
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(find.byTooltip('Finish'));
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Session summary'), findsOneWidget);
    await binding.takeScreenshot('06_summary');

    await t.pageBack();
    await t.pumpAndSettle();
    await binding.takeScreenshot('07_home_after_session');
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await binding.takeScreenshot('08_history');
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    await binding.takeScreenshot('09_settings');
    await t.scrollUntilVisible(find.text('PocketCoach AI'), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await binding.takeScreenshot('10_settings_bottom');
    await t.tap(find.byKey(const Key('open-demo')));
    for (var i = 0; i < 50; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await binding.takeScreenshot('11_demo');
    await t.tap(find.byTooltip('Finish'));
    await t.pumpAndSettle(const Duration(seconds: 2));
    await binding.takeScreenshot('12_demo_summary');
  });
}
