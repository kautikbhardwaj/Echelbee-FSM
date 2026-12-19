typedef VoiceTextCallback = void Function(String text);
typedef VoiceErrorCallback = void Function(String error);

bool get voiceCaptureSupported => false;
void startVoiceCapture(
  VoiceTextCallback onText,
  VoiceErrorCallback onError, {
  String language = 'en-IN',
}) {
  onError('Voice input is available in the web portal.');
}

void stopVoiceCapture() {}
void speakVoiceResponse(String text) {}
