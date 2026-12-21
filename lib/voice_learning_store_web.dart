import 'dart:convert';
import 'dart:html' as html;

const _key = 'echFsmVoiceLearningV1';

Map<String, dynamic> _read() {
  try {
    final value = jsonDecode(html.window.localStorage[_key] ?? '{}');
    return value is Map ? Map<String, dynamic>.from(value) : {};
  } catch (_) {
    return {};
  }
}

void _write(Map<String, dynamic> value) {
  try {
    html.window.localStorage[_key] = jsonEncode(value);
  } catch (_) {}
}

Future<Map<String, String>> loadVoiceAliases() async {
  final aliases = _read()['aliases'];
  return aliases is Map
      ? aliases.map((key, value) => MapEntry('$key', '$value'))
      : {};
}

Future<void> saveVoiceAlias(String spoken, String canonical) async {
  final data = _read();
  final aliases = data['aliases'] is Map
      ? Map<String, dynamic>.from(data['aliases'] as Map)
      : <String, dynamic>{};
  aliases[spoken] = canonical;
  data['aliases'] = aliases;
  _write(data);
}

Future<void> rememberVoiceUtterance(String text) async {
  final data = _read();
  final history = data['utterances'] is List
      ? List<String>.from(data['utterances'] as List)
      : <String>[];
  history.add(text.trim());
  data['utterances'] = history.length > 300
      ? history.sublist(history.length - 300)
      : history;
  _write(data);
}

Future<int> voiceLearningCount() async {
  final data = _read();
  final aliases = data['aliases'] is Map ? (data['aliases'] as Map).length : 0;
  final utterances = data['utterances'] is List
      ? (data['utterances'] as List).length
      : 0;
  return aliases + utterances;
}

Future<void> clearVoiceLearning() async {
  try {
    html.window.localStorage.remove(_key);
  } catch (_) {}
}
