import 'dart:typed_data';

import 'customer_pdf_reader_stub.dart'
    if (dart.library.io) 'customer_pdf_reader_native.dart'
    if (dart.library.js_interop) 'customer_pdf_reader_web.dart'
    as platform;

Future<List<List<String>>> readCustomerPdfRows(Uint8List bytes) =>
    platform.readCustomerPdfRows(bytes);
