import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('fsmRecognizeCounter')
external JSPromise<JSString> _recognize(JSUint8Array bytes);
Future<Map<String, dynamic>> recognizeCounter(Uint8List bytes) async =>
    Map<String, dynamic>.from(
      jsonDecode((await _recognize(bytes.toJS).toDart).toDart) as Map,
    );
