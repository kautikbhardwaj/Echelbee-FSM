typedef VoiceTextCallback = void Function(String text);
typedef VoiceErrorCallback = void Function(String error);
typedef VoiceWakeCallback = void Function();
typedef VoiceCompleteCallback = void Function();
typedef VoiceStateCallback = void Function(bool enabled);

bool get voiceCaptureSupported => false;
void startVoiceCapture(
  VoiceTextCallback onText,
  VoiceErrorCallback onError, {
  String language = 'en-IN',
}) {
  onError('Voice input is available in the web portal.');
}

void stopVoiceCapture() {}
void speakVoiceResponse(
  String text, {
  VoiceTextCallback? onInterrupt,
  VoiceCompleteCallback? onComplete,
}) {}
void stopSpeaking() {}
List<String> availableSpeechVoices() => const [];
void setSpeechSettings(String voice, double rate) {}
void autoStartWakeWord(
  VoiceWakeCallback onWake,
  VoiceErrorCallback onError,
  VoiceStateCallback onState, {
  String language = 'en-IN',
}) => onState(false);
void enableWakeWord(
  VoiceWakeCallback onWake,
  VoiceErrorCallback onError,
  VoiceStateCallback onState, {
  String language = 'en-IN',
}) => onState(false);
void disableWakeWord() {}
void pauseWakeWord() {}
