const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync('web/speech-control-103.js', 'utf8');

async function createWakeHarness(autoStart = false) {
  class MockRecognition {
    static latest;
    constructor() { MockRecognition.latest = this; }
    start() {}
    abort() {}
  }
  const window = {
    SpeechRecognition: MockRecognition,
    speechSynthesis: { cancel() {}, addEventListener() {} },
  };
  const navigator = {
    mediaDevices: {
      getUserMedia: async () => ({ getTracks: () => [{ stop() {} }] }),
    },
  };
  const context = {
    window,
    navigator,
    localStorage: { getItem: () => 'off', setItem() {} },
    setTimeout,
    clearTimeout,
  };
  vm.runInNewContext(source, context);
  let wakes = 0;
  const onWake = () => wakes++;
  if (autoStart) {
    window.echFsmVoice.autoStartWakeWord(onWake, () => {}, () => {});
  } else {
    window.echFsmVoice.enableWakeWord(onWake, () => {}, () => {});
  }
  await new Promise(resolve => setImmediate(resolve));
  return { recognition: MockRecognition.latest, get wakes() { return wakes; } };
}

async function checkWake(results) {
  const harness = await createWakeHarness();
  harness.recognition.onresult({ results: results.map(alternatives =>
    alternatives.map(transcript => ({ transcript }))) });
  assert.equal(harness.wakes, 1);
}

(async () => {
  await checkWake([['Hey'], ['H L B']]);
  await checkWake([['Hello aitch el bee']]);
  await checkWake([['Hello HLB', 'Hello help']]);
  await checkWake([['Hello, H L B']]);
  await checkWake([['Hey help']]);
  const defaultHarness = await createWakeHarness(true);
  defaultHarness.recognition.onresult({
    results: [['Hello'], ['HLB']].map(alternatives =>
      alternatives.map(transcript => ({ transcript }))),
  });
  assert.equal(defaultHarness.wakes, 1);
  process.stdout.write('Wake-word phrase checks passed.\n');
})().catch(error => {
  process.stderr.write(`${error.stack || error}\n`);
  process.exitCode = 1;
});
