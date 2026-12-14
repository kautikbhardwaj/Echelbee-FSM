/* Tesseract processes the photo inside this browser. Photos are not sent to its CDN. */
window.fsmRecognizeCounter = async function(bytes) {
  if (!window.Tesseract) await new Promise((resolve,reject) => {
    const script=document.createElement('script');
    script.src='https://cdn.jsdelivr.net/npm/tesseract.js@6.0.1/dist/tesseract.min.js';
    script.onload=resolve;script.onerror=()=>reject(Error('OCR engine could not load. Connect to the internet or enter readings manually.'));document.head.appendChild(script);
  });
  const worker=await Tesseract.createWorker('eng',1,{logger:()=>{}});
  try { const result=await worker.recognize(new Blob([bytes],{type:'image/jpeg'}));return JSON.stringify({text:result.data.text,confidence:result.data.confidence,lines:[]}); }
  finally { await worker.terminate(); }
};
