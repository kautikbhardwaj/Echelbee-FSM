import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/counter_parser.dart';

void main() {
  test('offline OCR distinguishes zero, missing fields and manufacturer uncertainty', () {
    final r = parseCounterLocally(
      'Serial No: TEST12345\nCopier:Color\n0\nPrinter:B & W\n900\nColor Total\n0',
    );
    expect(r['brand'], 'UNIDENTIFIED');
    expect(r['serialNumber'], 'TEST12345');
    expect((r['counters'] as Map)['copierColor'], 0);
    expect((r['counters'] as Map)['printerBw'], 900);
    expect((r['counters'] as Map).containsKey('scanner'), false);
  });
  test(
    'offline extraction accepts model families and a sharp monochrome report',
    () {
      final r = parseCounterLocally(
        'SHARP BP-21M42\nS/N:TEST887766\nBlack & White: 555000',
      );
      expect(r['brand'], 'SHARP');
      expect(r['model'], 'BP-21M42');
      expect((r['counters'] as Map)['bwTotal'], 555000);
    },
  );
}
