import 'dart:io';
import 'dart:typed_data';

import 'package:qnox_pdf_text/qnox_pdf_text.dart';

Future<List<List<String>>> readCustomerPdfRows(Uint8List bytes) async {
  final path =
      '${Directory.systemTemp.path}${Platform.pathSeparator}echelbee_customers_${DateTime.now().microsecondsSinceEpoch}.pdf';
  final file = File(path);
  try {
    await file.writeAsBytes(bytes, flush: true);
    final text = await QnoxPdfText().extractText(path);
    return text
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .map(_splitPdfLine)
        .toList();
  } finally {
    if (await file.exists()) await file.delete();
  }
}

List<String> _splitPdfLine(String line) {
  final byTab = line.split('\t');
  if (byTab.length > 1) return byTab.map((part) => part.trim()).toList();
  final byPipe = line.split('|');
  if (byPipe.length > 1) return byPipe.map((part) => part.trim()).toList();
  final byComma = line.split(',');
  if (byComma.length > 1) return byComma.map((part) => part.trim()).toList();
  final byColumns = line
      .trim()
      .split(RegExp(r'\s{2,}'))
      .map((part) => part.trim())
      .toList();
  return byColumns.length > 1 ? byColumns : [line.trim()];
}
