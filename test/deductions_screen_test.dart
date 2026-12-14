import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/workflow_portal.dart';
import 'package:fsm/workflow_insights.dart';

void main() {
  testWidgets(
    'deduction screen handles unavailable authentication without crashing during refresh',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: EmployeeDeductionsPage()),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('My deductions'), findsOneWidget);
    },
  );
  for (final entry in <String, Widget>{
    'Machine review queue': const MachineReviewQueuePage(),
    'Counter templates': const CounterTemplatePage(),
  }.entries) {
    testWidgets(
      '${entry.key} handles an unavailable backend without a refresh crash',
      (tester) async {
        await tester.pumpWidget(MaterialApp(home: entry.value));
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
