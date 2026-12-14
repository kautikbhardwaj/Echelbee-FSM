/// Generic, offline counter extraction. Missing and zero are distinct values.
Map<String, dynamic> parseCounterLocally(String text) {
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
      final n =
          number(tail) ?? (i + 1 < rows.length ? number(rows[i + 1]) : null);
      if (n != null && n >= 0) counters[alias.key] = n;
      break;
    }
  }
  final serial =
      RegExp(
        r'(?:Serial\s*(?:No\.?|Number)?|S\s*/\s*N|\bS\.?N\.?)\s*[:#-]?\s*([A-Z0-9][A-Z0-9-]{4,31})',
        caseSensitive: false,
      ).firstMatch(text)?.group(1)?.toUpperCase() ??
      '';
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
