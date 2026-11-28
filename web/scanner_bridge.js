// SPDX-License-Identifier: GPL-3.0-or-later
// Ponte entre a câmara do browser e o leitor da app (Flutter web).
//
// - A imagem da câmara é mostrada com object-fit: cover dentro do elemento
//   <video>; só a parte visível é analisada, e os cantos de cada código são
//   devolvidos em pixels do vídeo (a app faz o mesmo "cover" para desenhar).
// - Usa o leitor nativo do Chrome (BarcodeDetector, rápido e com vários
//   códigos por imagem) quando existe; senão ZXing num worker.
(function (global) {
  'use strict';
  const states = new WeakMap();
  const zxingFormats = {dataMatrix: 'DataMatrix', ean13: 'EAN13', ean8: 'EAN8', upcA: 'UPCA', upcE: 'UPCE', code128: 'Code128', code39: 'Code39', itf: 'ITF', codabar: 'Codabar'};
  const nativeFormats = {dataMatrix: 'data_matrix', ean13: 'ean_13', ean8: 'ean_8', upcA: 'upc_a', upcE: 'upc_e', code128: 'code_128', code39: 'code_39', itf: 'itf', codabar: 'codabar'};
  const nativeToZxing = {data_matrix: 'DataMatrix', ean_13: 'EAN13', ean_8: 'EAN8', upc_a: 'UPCA', upc_e: 'UPCE', code_128: 'Code128', code_39: 'Code39', itf: 'ITF', codabar: 'Codabar'};
  const MIN_INTERVAL_MS = 40;
  const ZXING_MAX_SIDE = 1100;

  const roi = value => {
    if (!value) return {left: 0, top: 0, right: 1, bottom: 1};
    const clamp = n => Math.max(0, Math.min(1, Number(n)));
    const left = clamp(value.left), top = clamp(value.top), right = clamp(value.right), bottom = clamp(value.bottom);
    return right > left && bottom > top ? {left, top, right, bottom} : {left: 0, top: 0, right: 1, bottom: 1};
  };

  // Parte do vídeo que se vê com object-fit: cover (em pixels do vídeo).
  const visibleRegion = (videoW, videoH, viewW, viewH) => {
    if (!viewW || !viewH) return {x: 0, y: 0, w: videoW, h: videoH};
    const scale = Math.max(viewW / videoW, viewH / videoH);
    const w = Math.min(videoW, viewW / scale), h = Math.min(videoH, viewH / scale);
    return {x: (videoW - w) / 2, y: (videoH - h) / 2, w, h};
  };

  const normalize = (result, width, height, crop) => {
    let text = result.text;
    if (result.format === 'UPCA' && /^0\d{12}$/.test(text)) text = text.slice(1);
    if (result.format === 'UPCE') {
      let extra;
      try { extra = JSON.parse(result.extra || '{}'); } catch (_) { return null; }
      if (!/^\d{8}$/.test(extra.UPCE || '')) return null;
      text = extra.UPCE;
    }
    const corners = Object.values(result.position || {}).map(p => ({x: p.x * (crop.scaleX || 1) + crop.x, y: p.y * (crop.scaleY || 1) + crop.y}));
    if (!text || corners.length !== 4) return null;
    return {rawValue: text, format: result.format, corners, videoWidth: width, videoHeight: height};
  };

  const normalizeNative = (code, width, height) => {
    const format = nativeToZxing[code.format];
    const corners = (code.cornerPoints || []).map(p => ({x: p.x, y: p.y}));
    if (!format || !code.rawValue || corners.length !== 4) return null;
    let text = code.rawValue;
    if (format === 'UPCA' && /^0\d{12}$/.test(text)) text = text.slice(1);
    return {rawValue: text, format, corners, videoWidth: width, videoHeight: height};
  };

  const insideRegion = (code, region) => {
    const cx = code.corners.reduce((s, p) => s + p.x, 0) / 4;
    const cy = code.corners.reduce((s, p) => s + p.y, 0) / 4;
    return cx >= region.x && cx <= region.x + region.w && cy >= region.y && cy <= region.y + region.h;
  };

  const createNativeDetector = async wanted => {
    if (!('BarcodeDetector' in global)) return null;
    try {
      const supported = await global.BarcodeDetector.getSupportedFormats();
      const formats = wanted.map(n => nativeFormats[n]).filter(f => f && supported.includes(f));
      // Sem Data Matrix nativo não compensa: os medicamentos usam-no.
      if (!formats.includes('data_matrix')) return null;
      return new global.BarcodeDetector({formats});
    } catch (_) {
      return null;
    }
  };

  global.opsScannerNormalizeResult = normalize;

  const resumeIfPaused = (video, current) => {
    if (!current() || global.document?.hidden || !video.paused) return false;
    try {
      Promise.resolve(video.play()).catch(error => { if (current()) console.warn('Scanner video could not resume:', error.message); });
      return true;
    } catch (error) {
      if (current()) console.warn('Scanner video could not resume:', error.message);
      return false;
    }
  };

  global.opsScannerStop = video => {
    const s = states.get(video);
    if (!s) return;
    s.active = false;
    clearTimeout(s.timer);
    s.worker?.terminate();
    s.reject?.(new Error('Camera stopped.'));
    s.reject = null;
    s.cancelMetadata?.();
    video.removeEventListener('pause', s.resume);
    s.stream?.getTracks().forEach(t => t.stop());
    video.srcObject = null;
    states.delete(video);
  };

  global.opsScannerStart = async (video, optionsJson, callback) => {
    global.opsScannerStop(video);
    const options = JSON.parse(optionsJson);
    const wanted = options.formats || [];
    const s = {active: true, stream: null, timer: 0, worker: null, reject: null, resume: null, lastCount: 0, detector: null};
    states.set(video, s);
    const current = () => s.active && states.get(video) === s;
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: false,
        video: {facingMode: {ideal: 'environment'}, width: {ideal: 1920}, height: {ideal: 1080}, frameRate: {ideal: 30}},
      });
      if (!current()) { stream.getTracks().forEach(t => t.stop()); throw new Error('Camera start cancelled.'); }
      s.stream = stream;
      // Tentar focagem contínua (ajuda nos Data Matrix pequenos).
      try {
        const track = stream.getVideoTracks()[0];
        const caps = track.getCapabilities?.() || {};
        if ((caps.focusMode || []).includes('continuous')) await track.applyConstraints({advanced: [{focusMode: 'continuous'}]});
      } catch (_) {}
      const metadata = new Promise((resolve, reject) => {
        const finish = error => { clearTimeout(timeout); video.onloadedmetadata = null; s.cancelMetadata = null; error ? reject(error) : resolve(); };
        const timeout = setTimeout(() => finish(new Error('Camera metadata timed out.')), 8000);
        s.cancelMetadata = () => finish(new Error('Camera start cancelled.'));
        video.onloadedmetadata = () => finish();
      });
      video.srcObject = stream;
      await metadata;
      await video.play();
      if (!current()) throw new Error('Camera start cancelled.');
      s.resume = () => resumeIfPaused(video, current);
      video.addEventListener('pause', s.resume);

      s.detector = await createNativeDetector(wanted);
      const canvas = document.createElement('canvas');
      const context = canvas.getContext('2d', {willReadFrequently: true});
      const ensureWorker = () => s.worker ??= new Worker('/scanner_decode_worker.js');

      const decodeZxing = async (w, h, region) => {
        const scale = Math.min(1, ZXING_MAX_SIDE / Math.max(region.w, region.h));
        const dw = Math.max(1, Math.round(region.w * scale)), dh = Math.max(1, Math.round(region.h * scale));
        if (canvas.width !== dw) canvas.width = dw;
        if (canvas.height !== dh) canvas.height = dh;
        context.drawImage(video, region.x, region.y, region.w, region.h, 0, 0, dw, dh);
        const pixels = context.getImageData(0, 0, dw, dh);
        const worker = ensureWorker();
        const results = await new Promise((resolve, reject) => {
          s.reject = reject;
          worker.onmessage = e => { s.reject = null; e.data.error ? reject(new Error(e.data.error)) : resolve(e.data.results); };
          worker.onerror = e => { s.reject = null; reject(new Error(e.message)); };
          worker.postMessage({buffer: pixels.data.buffer, width: dw, height: dh, maxSymbols: 12, formats: wanted.map(n => zxingFormats[n]).filter(Boolean)}, [pixels.data.buffer]);
        });
        return results.map(r => normalize(r, w, h, {x: region.x, y: region.y, scaleX: region.w / dw, scaleY: region.h / dh})).filter(Boolean);
      };

      const schedule = startedAt => {
        if (!current()) return;
        const wait = Math.max(0, MIN_INTERVAL_MS - (performance.now() - startedAt));
        s.timer = setTimeout(() => {
          if (!current()) return;
          if (video.requestVideoFrameCallback) video.requestVideoFrameCallback(() => decode());
          else decode();
        }, wait);
      };

      const decode = async () => {
        if (!current()) return;
        const startedAt = performance.now();
        try {
          if (video.paused) { resumeIfPaused(video, current); return; }
          const w = video.videoWidth, h = video.videoHeight;
          if (w > 0 && !document.hidden) {
            const region = visibleRegion(w, h, video.clientWidth, video.clientHeight);
            let codes;
            if (s.detector) {
              try {
                const found = await s.detector.detect(video);
                codes = found.map(c => normalizeNative(c, w, h)).filter(Boolean).filter(c => insideRegion(c, region));
              } catch (error) {
                console.warn('Native barcode detector failed, using ZXing:', error.message);
                s.detector = null;
                codes = await decodeZxing(w, h, region);
              }
            } else {
              codes = await decodeZxing(w, h, region);
            }
            // Também se envia (uma vez) a imagem vazia, para as molduras
            // saberem que os códigos saíram de vista.
            if (current() && (codes.length || s.lastCount)) {
              callback(JSON.stringify({videoWidth: w, videoHeight: h, engine: s.detector ? 'native' : 'zxing', codes}));
            }
            s.lastCount = codes.length;
          }
        } catch (error) {
          if (current()) console.warn('Scanner frame could not be decoded:', error.message);
        } finally {
          schedule(startedAt);
        }
      };
      schedule(0);
      return JSON.stringify({width: video.videoWidth, height: video.videoHeight, torch: false, numberOfCameras: null, engine: s.detector ? 'native' : 'zxing'});
    } catch (error) {
      if (current()) global.opsScannerStop(video);
      throw error;
    }
  };

  // A zona analisada é a parte visível do vídeo; a janela da app é ignorada.
  global.opsScannerSetWindow = () => {};

  if (typeof module !== 'undefined') module.exports = {roi, normalize, normalizeNative, visibleRegion, resumeIfPaused};
})(globalThis);
