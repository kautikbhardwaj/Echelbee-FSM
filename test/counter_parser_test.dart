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
  test('rotated report geometry follows the label baseline without borrowing another row', () {
    final r = parseCounterLocally(
      'Total\nScanner\n765\n123',
      lines: [
        {
          'text': 'Total',
          'bounds': {
            'left': 100,
            'top': 100,
            'width': 100,
            'height': 20,
            'slope': 0.1,
          },
        },
        {
          'text': 'Scanner',
          'bounds': {
            'left': 100,
            'top': 200,
            'width': 100,
            'height': 20,
            'slope': 0.1,
          },
        },
        {
          'text': '765',
          'bounds': {'left': 600, 'top': 150, 'width': 100, 'height': 20},
        },
        {
          'text': '123',
          'bounds': {'left': 600, 'top': 250, 'width': 100, 'height': 20},
        },
      ],
    );
    expect((r['counters'] as Map)['total'], 765);
    expect((r['counters'] as Map)['scanner'], 123);
  });
}
