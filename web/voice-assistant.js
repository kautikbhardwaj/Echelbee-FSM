(() => {
  const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
  let current;
  window.echFsmVoice = {
    supported: !!Recognition,
    start(onText, onError, language) {
      if (!Recognition) {
        onError('Speech recognition is not supported in this browser. Try Chrome or type your request.');
        return;
      }
      try {
        current?.abort();
        current = new Recognition();
        current.lang = language || 'en-IN';
        current.interimResults = false;
        current.continuous = false;
        current.maxAlternatives = 1;
        current.onresult = event => {
          const text = event.results?.[0]?.[0]?.transcript || '';
          if (text) onText(text);
        };
        current.onerror = event => onError(event.error || 'Microphone input failed. Check browser microphone permission.');
        current.start();
      } catch (error) {
        onError(String(error?.message || 'Could not start voice input.'));
      }
    },
    stop() {
      try { current?.stop(); } catch (_) {}
      current = undefined;
    },
    speak(text) {
      if (!('speechSynthesis' in window)) return;
      window.speechSynthesis.cancel();
      const utterance = new SpeechSynthesisUtterance(text);
      utterance.lang = /[\u0900-\u097F]/.test(text) ? 'hi-IN' : 'en-IN';
      window.speechSynthesis.speak(utterance);
    }
  };
})();
