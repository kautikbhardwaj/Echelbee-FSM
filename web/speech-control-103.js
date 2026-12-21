(() => {
  const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
  const wakePreferenceKey = 'echFsmWakeWordEnabled';
  let current;
  let wakeRecognizer;
  let wakeMode = false;
  let wakeCallbacks;
  let wakeRestart;
  let wakeStartId = 0;
  let wakePermissionStream;
  let selectedVoice = '';
  let speechRate = 1;
  let interruptionRecognizer;
  const microphonePermissionHelp = 'Chrome is blocking microphone access. Open the site controls beside the address bar, set Microphone to Allow, then reload the portal.';

  const normalizeBrands = value => String(value || '')
    .replace(/\b(?:r\s*[- ]\s*i\s*[- ]\s*c\s*[- ]\s*o\s*[- ]\s*h|r\s+i\s+c\s+o\s+h|r[e]?e?\s*coh?|reecoh|ricco|reco|riko)\b/gi, 'Ricoh')
    .replace(/\b(?:konica\s+minolta|conica\s+minolta|konika\s+minolta)\b/gi, 'Konica Minolta');

  const makeRecognition = (language, continuous) => {
    const recognition = new Recognition();
    recognition.lang = language || 'en-IN';
    recognition.interimResults = continuous;
    recognition.continuous = continuous;
    recognition.maxAlternatives = 5;
    if (window.SpeechGrammarList) {
      try {
        const grammars = new window.SpeechGrammarList();
        grammars.addFromString(
          '#JSGF V1.0; grammar echelbee; public <brand> = Ricoh | Sharp | Konica Minolta; public <wake> = Hey HLB | Hey Ech El Bee | Hey Echelbee;',
          1,
        );
        recognition.grammars = grammars;
      } catch (_) {}
    }
    return recognition;
  };

  const normalizeWakePhrase = value => String(value || '')
    .toLowerCase()
    .replace(/[.,!?;:]+/g, ' ')
    .replace(/\b(?:aitch|age)\s+(?:el|ell|l)\s+(?:bee|b)\b/g, 'hlb')
    .replace(/\b(?:h|aitch)\s*(?:el|ell|l)\s*(?:bee|b)\b/g, 'hlb')
    .replace(/\s+/g, ' ')
    .trim();

  const containsWakePhrase = text =>
    /\b(?:hey|hi|hello)\s+(?:hlb|help|echelbee|ech\s+el\s+bee|el\s+bee)\b/i
      .test(normalizeWakePhrase(normalizeBrands(text)));

  const stopWakePermissionStream = () => {
    wakePermissionStream?.getTracks().forEach(track => track.stop());
    wakePermissionStream = undefined;
  };

  const releaseWake = () => {
    clearTimeout(wakeRestart);
    wakeRestart = undefined;
    const active = wakeRecognizer;
    wakeRecognizer = undefined;
    stopWakePermissionStream();
    if (active) {
      active.onend = null;
      try { active.abort(); } catch (_) {}
    }
  };

  const stopInterruptionListening = () => {
    const active = interruptionRecognizer;
    interruptionRecognizer = undefined;
    if (active) {
      active.onend = null;
      try { active.abort(); } catch (_) {}
    }
  };

  const listenForWakeWord = () => {
    if (!Recognition || !wakeMode || wakeRecognizer) return;
    const recognition = makeRecognition(wakeCallbacks.language, true);
    wakeRecognizer = recognition;
    recognition.onstart = stopWakePermissionStream;
    recognition.onresult = event => {
      const results = event.results || [];
      const chunks = [];
      for (let i = Math.max(0, results.length - 8); i < results.length; i++) {
        const result = event.results[i];
        const alternatives = Array.from(result, item => normalizeBrands(item.transcript || ''));
        const context = chunks.join(' ');
        for (const candidate of alternatives) {
          if (containsWakePhrase(`${context} ${candidate}`)) {
            wakeMode = false;
            releaseWake();
            window.speechSynthesis?.cancel();
            wakeCallbacks.onWake();
            return;
          }
        }
        const preferred = alternatives[0] || '';
        chunks.push(preferred);
      }
      if (containsWakePhrase(chunks.join(' '))) {
        wakeMode = false;
        releaseWake();
        window.speechSynthesis?.cancel();
        wakeCallbacks.onWake();
      }
    };
    recognition.onerror = event => {
      if (event.error === 'not-allowed' || event.error === 'service-not-allowed') {
        wakeMode = false;
        releaseWake();
        wakeCallbacks.onState(false);
        wakeCallbacks.onError(microphonePermissionHelp);
      }
    };
    recognition.onend = () => {
      if (wakeRecognizer === recognition) wakeRecognizer = undefined;
      if (wakeMode) wakeRestart = setTimeout(listenForWakeWord, 350);
    };
    try {
      recognition.start();
    } catch (_) {
      wakeRecognizer = undefined;
      if (wakeMode) wakeRestart = setTimeout(listenForWakeWord, 900);
    }
  };

  const beginWakeWord = async (callbacks, persist) => {
    const startId = ++wakeStartId;
    if (!Recognition || !navigator.mediaDevices?.getUserMedia) {
      callbacks.onError('Wake-word listening is unavailable in this browser. Use Chrome on the secure portal.');
      callbacks.onState(false);
      return;
    }
    if (persist) localStorage.setItem(wakePreferenceKey, 'on');
    callbacks.onState(true);
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (startId !== wakeStartId) {
        stream.getTracks().forEach(track => track.stop());
        return;
      }
      wakePermissionStream = stream;
      wakeCallbacks = callbacks;
      wakeCallbacks.language = callbacks.language || 'en-IN';
      wakeMode = true;
      listenForWakeWord();
      setTimeout(stopWakePermissionStream, 1500);
    } catch (_) {
      if (startId !== wakeStartId) return;
      wakeMode = false;
      callbacks.onState(false);
      callbacks.onError(microphonePermissionHelp);
    }
  };

  window.echFsmVoice = {
    supported: !!Recognition,
    start(onText, onError, language) {
      if (!Recognition) {
        onError('Speech recognition is not supported in this browser. Try Chrome or type your request.');
        return;
      }
      window.speechSynthesis?.cancel();
      stopInterruptionListening();
      releaseWake();
      wakeMode = false;
      try {
        if (current) {
          current.onresult = null;
          current.onerror = null;
          current.onend = null;
          try { current.abort(); } catch (_) {}
        }
        current = makeRecognition(language || 'en-IN', false);
        current.onresult = event => {
          const results = event.results?.[0];
          if (!results?.length) return;
          const candidates = Array.from(results, item => normalizeBrands(item.transcript || ''));
          candidates.sort((a, b) => {
            const brandScore = value => /ricoh|sharp|konica|serial|organization|attendance/i.test(value) ? 1 : 0;
            return brandScore(b) - brandScore(a) || b.length - a.length;
          });
          if (candidates[0]) onText(candidates[0]);
        };
        current.onerror = event => {
          if (event.error !== 'aborted') {
            onError(event.error || 'Microphone input failed. Check browser microphone permission.');
          }
        };
        current.onend = () => { current = undefined; };
        current.start();
      } catch (error) {
        onError(String(error?.message || 'Could not start voice input.'));
      }
    },
    stop() {
      try {
        if (current) {
          current.onresult = null;
          current.onerror = null;
          current.onend = null;
          current.abort();
        }
      } catch (_) {}
      current = undefined;
    },
    stopSpeaking() {
      try { window.speechSynthesis?.cancel(); } catch (_) {}
      stopInterruptionListening();
    },
    speak(text, onInterrupt, onComplete) {
      if (!('speechSynthesis' in window)) {
        onComplete?.();
        return;
      }
      stopInterruptionListening();
      window.speechSynthesis.cancel();
      const spokenText = normalizeBrands(text);
      let interrupted = false;
      const utterance = new SpeechSynthesisUtterance(spokenText);
      const selectedLanguage = selectedVoice.split(' · ').pop();
      utterance.lang = /[\u0900-\u097F]/.test(text)
        ? 'hi-IN'
        : (/^(en|hi)(-|$)/i.test(selectedLanguage) ? selectedLanguage : 'en-IN');
      utterance.rate = speechRate;
      const voices = window.speechSynthesis.getVoices();
      const selected = voices.find(voice => `${voice.name} · ${voice.lang}` === selectedVoice);
      if (selected) utterance.voice = selected;
      utterance.onend = () => {
        if (!interrupted) {
          stopInterruptionListening();
          onComplete?.();
        }
      };
      utterance.onerror = () => {
        if (!interrupted) {
          stopInterruptionListening();
          onComplete?.();
        }
      };
      window.speechSynthesis.speak(utterance);
      if (Recognition && typeof onInterrupt === 'function') {
        try {
          const recognizer = makeRecognition(utterance.lang, true);
          interruptionRecognizer = recognizer;
          const expected = spokenText.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
          recognizer.onresult = event => {
            for (let i = event.resultIndex || 0; i < event.results.length; i++) {
              const result = event.results[i];
              const candidate = normalizeBrands(result[0]?.transcript || '').toLowerCase()
                .replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
              if (!candidate || candidate.length < 3) continue;
              const sameAsSpeech = expected.includes(candidate) || candidate.includes(expected.slice(0, Math.min(24, expected.length)));
              if (sameAsSpeech) continue;
              if (!interrupted) {
                interrupted = true;
                window.speechSynthesis?.cancel();
              }
              if (result.isFinal) {
                stopInterruptionListening();
                onInterrupt(normalizeBrands(result[0]?.transcript || ''));
                return;
              }
            }
          };
          recognizer.onerror = stopInterruptionListening;
          recognizer.onend = () => {
            if (interruptionRecognizer === recognizer) interruptionRecognizer = undefined;
          };
          recognizer.start();
        } catch (_) { stopInterruptionListening(); }
      }
    },
    voices() {
      return (window.speechSynthesis?.getVoices() || [])
        .filter(voice => /^(en|hi)(-|$)/i.test(voice.lang))
        .map(voice => `${voice.name} · ${voice.lang}`);
    },
    setSpeechSettings(name, rate) {
      selectedVoice = name || '';
      speechRate = Math.max(0.7, Math.min(1.4, Number(rate) || 1));
    },
    autoStartWakeWord(onWake, onError, onState, language) {
      // Default on every portal load; a manual off applies until this page is reopened.
      beginWakeWord({ onWake, onError, onState, language }, false);
    },
    enableWakeWord(onWake, onError, onState, language) {
      stopInterruptionListening();
      releaseWake();
      wakeMode = false;
      beginWakeWord({ onWake, onError, onState, language }, true);
    },
    disableWakeWord() {
      wakeStartId++;
      localStorage.setItem(wakePreferenceKey, 'off');
      wakeMode = false;
      releaseWake();
      wakeCallbacks?.onState(false);
    },
    pauseWakeWord() {
      wakeStartId++;
      wakeMode = false;
      releaseWake();
    },
  };
  window.speechSynthesis?.addEventListener('voiceschanged', () => {});
})();
