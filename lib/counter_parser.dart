/// Generic, offline counter extraction. Missing and zero are distinct values.
Map<String, dynamic> parseCounterLocally(
  String text, {
  List<dynamic> lines = const [],
}) {
  final rows = text
      .split(RegExp(r'[\r\n]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final aliases = <String, String>{
    'copierColor': r'\bcop(?:ier|y)\s*[: -]?\s*(?:colou?r|full\s*colou?r)',
    'copierBw': r'\bcop(?:ier|y)\s*[: -]?\s*(?:b\s*&\s*w|black\s*(?:&|and)\s*white|mono)',
    'printerColor': r'\bprint(?:er)?\s*[: -]?\s*(?:colou?r|full\s*colou?r)',
    'printerBw': r'\bprint(?:er)?\s*[: -]?\s*(?:b\s*&\s*w|black\s*(?:&|and)\s*white|mono)',
    'colorTotal': r'\b(?:colou?r\s*total|total\s*colou?r|full\s*colou?r)\b',
    'bwTotal': r'\b(?:b\s*&\s*w\s*total|total\s*b\s*&\s*w|black\s*(?:&|and)\s*white|monochrome|mono\s*total)\b',
    'duplex': r'\b(?:duplex|double\s*sided)\b',
    'scanner': r'\bscan(?:ner|s)?\b',
    'fax': r'\bfax\b',
    'a3': r'\bA3(?:\s*(?:counter|total|pages))?\b',
    'a4': r'\bA4(?:\s*(?:counter|total|pages))?\b',
    'total': r'^\s*(?:[■□*]\s*)?(?:total(?:\s*(?:counter|count|pages|impressions))?|meter\s*(?:reading|total)|grand\s*total)\s*[: -]?',
  };
  int? number(String s) => RegExp(r'^\s*[\d, ]{1,18}\s*$').hasMatch(s)
      ? int.tryParse(s.replaceAll(RegExp('[, ]'), ''))
      : null;
  final counters = <String, int>{};
  for (var i = 0; i < rows.length; i++) {
    for (final alias in aliases.entries) {
      final match = RegExp(
        alias.value,
        caseSensitive: false,
      ).firstMatch(rows[i]);
      if (match == null) continue;
      final tail = rows[i]
          .substring(match.end)
          .replaceFirst(RegExp(r'^\s*[:=-]?\s*'), '');
      int? n = number(tail);
      if (n == null) {
        final matching = lines
            .whereType<Map>()
            .where((line) => '${line['text']}'.trim() == rows[i])
            .firstOrNull;
        final bounds = matching?['bounds'];
        if (bounds is Map) {
          final top = (bounds['top'] as num? ?? 0).toDouble(),
              left = (bounds['left'] as num? ?? 0).toDouble(),
              height = (bounds['height'] as num? ?? 20).toDouble();
          final candidates =
              lines.whereType<Map>().where((line) {
                final b = line['bounds'];
                return b is Map &&
                    number('${line['text']}') != null &&
                    ((b['top'] as num? ?? 0) - top).abs() <
                        (height > 20 ? height : 20) &&
                    (b['left'] as num? ?? 0) > left;
              }).toList()..sort(
                (a, b) => ((a['bounds']['left'] as num).compareTo(
                  b['bounds']['left'] as num,
                )),
              );
          if (candidates.isNotEmpty) n = number('${candidates.first['text']}');
        }
      }
      n ??= i + 1 < rows.length ? number(rows[i + 1]) : null;
      if (n != null && n >= 0) counters[alias.key] = n;
      break;
    }
  }
  final rawSerial =
      RegExp(
        r'(?:Serial\s*(?:No\.?|Number)?|S\s*/\s*N|\bS\.?N\.?)\s*[:#-]?\s*([A-Z0-9][A-Z0-9-]{4,31})',
        caseSensitive: false,
      ).firstMatch(text)?.group(1)?.toUpperCase() ??
      '';
  var serial = RegExp(r'\d').hasMatch(rawSerial) ? rawSerial : '';
  if (serial.isEmpty) {
    final label = lines
        .whereType<Map>()
        .where(
          (line) =>
              RegExp(
                r'^(?:Serial\s*(?:No\.?|Number)?|S\s*/\s*N)\s*[:#.-]*$',
                caseSensitive: false,
              ).hasMatch('${line['text']}'.trim()) &&
              line['bounds'] is Map,
        )
        .firstOrNull;
    if (label != null) {
      final b = label['bounds'] as Map;
      final candidates =
          lines.whereType<Map>().where((line) {
            final bounds = line['bounds'];
            return bounds is Map &&
                RegExp(
                  r'^[A-Z0-9][A-Z0-9-]{4,31}$',
                  caseSensitive: false,
                ).hasMatch('${line['text']}'.trim()) &&
                RegExp(r'\d').hasMatch('${line['text']}') &&
                (bounds['left'] as num) > (b['left'] as num) &&
                ((bounds['top'] as num) +
                            (bounds['height'] as num) / 2 -
                            (b['top'] as num) -
                            (b['height'] as num) / 2 -
                            ((b['slope'] as num?) ?? 0) *
                                ((bounds['left'] as num) +
                                    (bounds['width'] as num) / 2 -
                                    (b['left'] as num) -
                                    (b['width'] as num) / 2))
                        .abs() <
                    (b['height'] as num);
          }).toList()..sort(
            (a, b) => (a['bounds']['left'] as num).compareTo(
              b['bounds']['left'] as num,
            ),
          );
      if (candidates.isNotEmpty)
        serial = '${candidates.first['text']}'.trim().toUpperCase();
    }
  }

  final model =
      RegExp(
        r'\b(?:BP|MX|AR|IM|MP|SP|M|P)[ -]?(?:C|MC)?\d{2,5}(?:[A-Z]\d{1,4})?[A-Z0-9-]{0,8}\b',
        caseSensitive: false,
      ).firstMatch(text)?.group(0) ??
      '';
  final brand = RegExp(r'\bRICOH\b', caseSensitive: false).hasMatch(text)
      ? 'RICOH'
      : RegExp(r'\bSHARP\b', caseSensitive: false).hasMatch(text)
      ? 'SHARP'
      : 'UNIDENTIFIED';
  return {
    'brand': brand,
    'model': model,
    'serialNumber': serial,
    'counters': counters,
    'warnings': [
      if (serial.isEmpty) 'missing_serial_number',
      if (brand == 'UNIDENTIFIED') 'manufacturer_unidentified',
      if (counters.isEmpty) 'no_readable_counter',
    ],
  };
}
