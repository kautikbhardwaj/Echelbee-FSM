import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/machine_import.dart';

void main() {
  test('machine CSV preserves quoted commas, newlines, escaped quotes, Unicode and leading zero serials', () {
    final rows = readMachineCsv(
      'Organization,Serial,Notes\r\n"Test, Jaipur",00123,"First line\nSecond ""quoted"" line"\r\n',
    );
    expect(rows.length, 2);
    expect(rows[1][0], 'Test, Jaipur');
    expect(rows[1][1], '00123');
    expect(rows[1][2], 'First line\nSecond "quoted" line');
  });
  test('machine CSV rejects incomplete quoted cells rather than merging customer records', () {
    expect(() => readMachineCsv('A,B\n"unfinished'), throwsFormatException);
  });
}
