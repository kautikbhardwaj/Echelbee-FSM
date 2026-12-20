import 'dart:js_interop';

typedef VoiceTextCallback = void Function(String text);
typedef VoiceErrorCallback = void Function(String error);
typedef VoiceWakeCallback = void Function();
typedef VoiceCompleteCallback = void Function();
typedef VoiceStateCallback = void Function(bool enabled);

@JS('window.echFsmVoice.supported')
external JSBoolean get _supported;

@JS('window.echFsmVoice.start')
external void _start(JSFunction onText, JSFunction onError, JSString language);

@JS('window.echFsmVoice.stop')
external void _stop();

@JS('window.echFsmVoice.speak')
external void _speak(
  JSString text,
  JSFunction onInterrupt,
  JSFunction onComplete,
);

@JS('window.echFsmVoice.stopSpeaking')
external void _stopSpeaking();

@JS('window.echFsmVoice.voices')
external JSArray<JSString> _voices();

@JS('window.echFsmVoice.setSpeechSettings')
external void _setSpeechSettings(JSString name, JSNumber rate);

@JS('window.echFsmVoice.autoStartWakeWord')
external void _autoStartWakeWord(
  JSFunction onWake,
  JSFunction onError,
  JSFunction onState,
  JSString language,
);

@JS('window.echFsmVoice.enableWakeWord')
external void _enableWakeWord(
  JSFunction onWake,
  JSFunction onError,
  JSFunction onState,
  JSString language,
);

@JS('window.echFsmVoice.disableWakeWord')
external void _disableWakeWord();

@JS('window.echFsmVoice.pauseWakeWord')
external void _pauseWakeWord();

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
void speakVoiceResponse(
  String text, {
  VoiceTextCallback? onInterrupt,
  VoiceCompleteCallback? onComplete,
}) =>
    _speak(
      text.toJS,
      ((JSString value) => onInterrupt?.call(value.toDart)).toJS,
      (() => onComplete?.call()).toJS,
    );
void stopSpeaking() => _stopSpeaking();
List<String> availableSpeechVoices() =>
    _voices().toDart.map((voice) => voice.toDart).toList(growable: false);
void setSpeechSettings(String voice, double rate) =>
    _setSpeechSettings(voice.toJS, rate.toJS);

void autoStartWakeWord(
  VoiceWakeCallback onWake,
  VoiceErrorCallback onError,
  VoiceStateCallback onState, {
  String language = 'en-IN',
}) => _autoStartWakeWord(
  onWake.toJS,
  ((JSString value) => onError(value.toDart)).toJS,
  ((JSBoolean value) => onState(value.toDart)).toJS,
  language.toJS,
);

void enableWakeWord(
  VoiceWakeCallback onWake,
  VoiceErrorCallback onError,
  VoiceStateCallback onState, {
  String language = 'en-IN',
}) => _enableWakeWord(
  onWake.toJS,
  ((JSString value) => onError(value.toDart)).toJS,
  ((JSBoolean value) => onState(value.toDart)).toJS,
  language.toJS,
);

void disableWakeWord() => _disableWakeWord();
void pauseWakeWord() => _pauseWakeWord();
