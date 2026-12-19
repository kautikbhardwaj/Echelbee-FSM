import 'dart:js_interop';

typedef VoiceTextCallback = void Function(String text);
typedef VoiceErrorCallback = void Function(String error);

@JS('window.echFsmVoice.supported')
external JSBoolean get _supported;

@JS('window.echFsmVoice.start')
external void _start(JSFunction onText, JSFunction onError, JSString language);

@JS('window.echFsmVoice.stop')
external void _stop();

@JS('window.echFsmVoice.speak')
external void _speak(JSString text);

bool get voiceCaptureSupported {
  try {
    return _supported.toDart;
  } catch (_) {
    return false;
  }
}

void startVoiceCapture(
  VoiceTextCallback onText,
  VoiceErrorCallback onError, {
  String language = 'en-IN',
}) {
  _start(
    ((JSString value) => onText(value.toDart)).toJS,
    ((JSString value) => onError(value.toDart)).toJS,
    language.toJS,
  );
}

void stopVoiceCapture() => _stop();
void speakVoiceResponse(String text) => _speak(text.toJS);
