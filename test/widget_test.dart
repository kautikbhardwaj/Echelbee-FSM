import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/main.dart';

void main() {
  testWidgets('app displays its animated splash during startup', (
    tester,
  ) async {
    final startup = Completer<void>();
    await tester.pumpWidget(EchElBeeApp(startup: startup.future));

    expect(find.byType(EchElBeeApp), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });
}
