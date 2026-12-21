String normalizeMachineVoiceText(String value) => value
    .toLowerCase()
    .replaceAll(
      RegExp(
        r'\b(?:r\s*[- ]\s*i\s*[- ]\s*c\s*[- ]\s*o\s*[- ]\s*h|r\s+i\s+c\s+o\s+h)\b',
      ),
      'ricoh',
    )
    .replaceAll(RegExp(r'\b(?:recoh|reecoh|ricco|riko|reekoh)\b'), 'ricoh')
    .replaceAll(RegExp(r'\b(?:sharp|sharpe)\b'), 'sharp')
    .replaceAll(RegExp(r'\b(?:conica|konika)\s+minolta\b'), 'konica minolta')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String cleanVoiceFilterValue(String value) {
  var clean = normalizeMachineVoiceText(value);
  clean = clean.replaceFirst(
    RegExp(r'\b(?:in|from) (?:our |the )?database\b.*$'),
    '',
  );
  clean = clean.replaceFirst(
    RegExp(r'\b(?:in|from) (?:our |the )?(?:records|system)\b.*$'),
    '',
  );
  clean = clean.replaceFirst(RegExp(r'\b(?:please|thanks|thank you)\b.*$'), '');
  return clean.trim();
}

bool machineVoiceTextMatches(String source, String query) {
  final normalizedSource = normalizeMachineVoiceText(source);
  final normalizedQuery = normalizeMachineVoiceText(query);
  if (normalizedQuery.isEmpty) return true;
  if (normalizedSource.contains(normalizedQuery)) return true;

  final compactSource = normalizedSource.replaceAll(' ', '');
  final compactQuery = normalizedQuery.replaceAll(' ', '');
  if (compactQuery.length >= 4 && compactSource.contains(compactQuery)) {
    return true;
  }

  final sourceWords = normalizedSource
      .split(' ')
      .where((word) => word.isNotEmpty);
  final sourceWordList = sourceWords.toList(growable: false);
  return normalizedQuery
      .split(' ')
      .where((word) => word.isNotEmpty)
      .every(
        (word) => sourceWordList.any(
          (candidate) => _voiceWordMatches(candidate, word),
        ),
      );
}

bool _voiceWordMatches(String source, String query) {
  if (source == query || source.contains(query) || query.contains(source)) {
    return true;
  }
  if (query.length < 5 || source.length < 5) return false;
  final tolerance = query.length >= 6 ? 3 : 1;
  if ((source.length - query.length).abs() > tolerance) return false;

  var previous = List<int>.generate(query.length + 1, (index) => index);
  for (var row = 1; row <= source.length; row++) {
    final current = List<int>.filled(query.length + 1, tolerance + 1);
    current[0] = row;
    for (var column = 1; column <= query.length; column++) {
      final substitution =
          previous[column - 1] +
          (source.codeUnitAt(row - 1) == query.codeUnitAt(column - 1) ? 0 : 1);
      current[column] = [
        previous[column] + 1,
        current[column - 1] + 1,
        substitution,
      ].reduce((a, b) => a < b ? a : b);
    }
    previous = current;
  }
  return previous[query.length] <= tolerance;
}
