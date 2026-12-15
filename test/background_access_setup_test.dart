import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/background_access_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('in.echelbee.fsm/monitoring');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final allowed = <String, dynamic>{
    'preciseLocation': true,
    'backgroundLocation': true,
    'systemLocation': true,
    'batteryUnrestricted': true,
    'powerSaverOff': true,
    'appBackgroundAllowed': true,
    'backgroundData': true,
    'notifications': true,
    'calls': true,
  };
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  testWidgets('complete setup does not prompt again', (tester) async {
    messenger.setMockMethodCallHandler(channel, (call) async => allowed);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showBackgroundAccessSetup(context, onlyIfIncomplete: true),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Set up work access'), findsNothing);
  });
  testWidgets(
    'foreground permission alone never counts as complete background setup',
    (tester) async {
      var status = {
        ...allowed,
        'backgroundLocation': false,
        'batteryUnrestricted': false,
      };
      final settings = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'monitoringAccessStatus') return status;
        if (call.method == 'openMonitoringAccessSetting') {
          settings.add((call.arguments as Map)['setting'] as String);
          return true;
        }
        throw PlatformException(code: 'unexpected');
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showBackgroundAccessSetup(context, onlyIfIncomplete: true),
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(find.text('Set up work access'), findsOneWidget);
      expect(find.text('Finish setup'), findsNothing);
      final row = find.widgetWithText(ListTile, 'Allow all the time');
      final open = find.descendant(of: row, matching: find.text('Open'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(settings, ['app']);
      status = {...allowed};
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Finish setup'), findsOneWidget);
      await tester.tap(find.text('Finish setup'));
      await tester.pumpAndSettle();
      expect(find.text('Set up work access'), findsNothing);
    },
  );
}
