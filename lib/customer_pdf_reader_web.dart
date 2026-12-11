import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

const _pdfJsVersion = '3.11.174';
const _pdfJsScript =
    'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/$_pdfJsVersion/pdf.min.js';
const _pdfJsWorker =
    'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/$_pdfJsVersion/pdf.worker.min.js';

Future<void>? _pdfJsLoading;

Future<void> _loadPdfJs() => _pdfJsLoading ??= _loadPdfJsScript();

Future<void> _loadPdfJsScript() async {
  final existing = web.document.getElementById('echelbee-pdfjs-loader');
  if (existing == null) {
    final script = web.HTMLScriptElement()
      ..id = 'echelbee-pdfjs-loader'
      ..src = _pdfJsScript
      ..async = true;
    final loaded = script.onLoad.first;
    web.document.head!.append(script);
    await loaded.timeout(const Duration(seconds: 25));
  }
  _pdfJsGlobalWorkerOptions['workerSrc'] = _pdfJsWorker.toJS;
}

Future<List<List<String>>> readCustomerPdfRows(Uint8List bytes) async {
  await _loadPdfJs();
  final parameters = JSObject()..['data'] = bytes.toJS;
  final document = await _pdfJsGetDocument(parameters).promise.toDart;
  final rows = <List<String>>[];
  for (var pageNumber = 1; pageNumber <= document.numPages; pageNumber++) {
    final page = await document.getPage(pageNumber).toDart;
    final content = await page.getTextContent().toDart;
    final fragments = <_PdfFragment>[];
    for (final item in content.items.toDart) {
      final text = item.str?.trim() ?? '';
      if (text.isEmpty) continue;
      final x = item.transform[4].toDartDouble;
      final y = item.transform[5].toDartDouble;
      fragments.add(_PdfFragment(text, x, y, x + item.width.toDouble()));
    }
    fragments.sort((a, b) {
      final vertical = b.y.compareTo(a.y);
      return vertical != 0 ? vertical : a.x.compareTo(b.x);
    });
    final lines = <_PdfLine>[];
    for (final fragment in fragments) {
      _PdfLine? target;
      for (final line in lines.reversed.take(3)) {
        if ((line.y - fragment.y).abs() <= 4) {
          target = line;
          break;
        }
      }
      (target ?? (lines..add(_PdfLine(fragment.y))).last).fragments.add(
        fragment,
      );
    }
    for (final line in lines) {
      line.fragments.sort((a, b) => a.x.compareTo(b.x));
      final cells = <String>[];
      final current = StringBuffer();
      double? previousRight;
      for (final fragment in line.fragments) {
        if (previousRight != null && fragment.x - previousRight > 18) {
          if (current.isNotEmpty) {
            cells.add(current.toString().trim());
            current.clear();
          }
        } else if (current.isNotEmpty && !current.toString().endsWith(' ')) {
          current.write(' ');
        }
        current.write(fragment.text);
        previousRight = fragment.right;
      }
      if (current.isNotEmpty) cells.add(current.toString().trim());
      if (cells.isNotEmpty) rows.add(cells);
    }
  }
  document.destroy();
  return rows;
}

@JS('pdfjsLib.getDocument')
external _PdfJsLoadingTask _pdfJsGetDocument(JSAny parameters);

@JS('pdfjsLib.GlobalWorkerOptions')
external JSObject get _pdfJsGlobalWorkerOptions;

@JS()
extension type _PdfJsLoadingTask._(JSObject _) implements JSObject {
  external JSPromise<_PdfJsDocument> get promise;
}

@JS()
extension type _PdfJsDocument._(JSObject _) implements JSObject {
  external int get numPages;
  external JSPromise<_PdfJsPage> getPage(int pageNumber);
  external void destroy();
}

@JS()
extension type _PdfJsPage._(JSObject _) implements JSObject {
  external JSPromise<_PdfJsTextContent> getTextContent();
}

@JS()
extension type _PdfJsTextContent._(JSObject _) implements JSObject {
  external JSArray<_PdfJsTextItem> get items;
}

@JS()
extension type _PdfJsTextItem._(JSObject _) implements JSObject {
  external String? get str;
  external JSArray<JSNumber> get transform;
  external num get width;
}

class _PdfFragment {
  const _PdfFragment(this.text, this.x, this.y, this.right);
  final String text;
  final double x;
  final double y;
  final double right;
}

class _PdfLine {
  _PdfLine(this.y);
  final double y;
  final List<_PdfFragment> fragments = [];
}
