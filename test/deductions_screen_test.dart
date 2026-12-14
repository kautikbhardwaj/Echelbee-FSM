import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/workflow_portal.dart';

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
}
