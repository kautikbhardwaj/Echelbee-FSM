import 'package:fsm/work_order_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Admin work-order closure', () {
    test('rejects closing when no Engineer report exists', () {
      expect(adminCanCloseWorkOrder({'status': 'assigned'}), isFalse);
    });

    test('rejects report data without its generated PDF', () {
      expect(
        adminCanCloseWorkOrder({
          'reportData': {'customerName': 'QA Customer'},
        }),
        isFalse,
      );
    });

    test('allows closing when the saved report and PDF both exist', () {
      expect(
        adminCanCloseWorkOrder({
          'reportData': {'customerName': 'QA Customer'},
          'reportPdfBase64': 'c3ludGhldGljLXBkZg==',
        }),
        isTrue,
      );
    });
  });
}
