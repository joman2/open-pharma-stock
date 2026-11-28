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
  const ZXING_MAX_SIDE = 900;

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
    const s = {active: true, stream: null, timer: 0, worker: null, reject: null, resume: null, lastCount: 0, detector: null, track: null, torch: false, frames: [], decodeMs: 0};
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
        s.track = track;
        const caps = track.getCapabilities?.() || {};
        s.torch = !!caps.torch;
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
          worker.postMessage({buffer: pixels.data.buffer, width: dw, height: dh, maxSymbols: 8, formats: wanted.map(n => zxingFormats[n]).filter(Boolean)}, [pixels.data.buffer]);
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
            const now = performance.now();
            s.decodeMs = s.decodeMs * 0.8 + (now - startedAt) * 0.2;
            s.frames.push(now);
            while (s.frames.length && now - s.frames[0] > 1000) s.frames.shift();
            overlay.stats = `${s.detector ? 'nativo' : 'zxing'} · ${s.frames.length}/s · ${Math.round(s.decodeMs)} ms`;
          }
        } catch (error) {
          if (current()) console.warn('Scanner frame could not be decoded:', error.message);
        } finally {
          schedule(startedAt);
        }
      };
      schedule(0);
      overlay.video = video;
      startOverlayLoop();
      return JSON.stringify({width: video.videoWidth, height: video.videoHeight, torch: s.torch, numberOfCameras: null, engine: s.detector ? 'native' : 'zxing'});
    } catch (error) {
      if (current()) global.opsScannerStop(video);
      throw error;
    }
  };

  // A zona analisada é a parte visível do vídeo; a janela da app é ignorada.
  global.opsScannerSetWindow = () => {};

  // Lanterna: devolve o estado final (true/false) ou null se não houver.
  global.opsScannerSetTorch = async (video, on) => {
    const s = states.get(video);
    if (!s?.track || !s.torch) return null;
    try {
      await s.track.applyConstraints({advanced: [{torch: !!on}]});
      return !!on;
    } catch (error) {
      console.warn('Torch could not change:', error.message);
      return null;
    }
  };

  // ---------------------------------------------------------------------
  // Molduras desenhadas aqui, num <canvas> por cima do vídeo, a 60 fps.
  // A app só envia os alvos (cantos em px do elemento, cor, etiqueta) a
  // cada leitura; o desenho e a animação não passam pelo Flutter.
  // ---------------------------------------------------------------------
  const overlay = {video: null, targets: new Map(), shown: new Map(), raf: 0, last: 0, stats: ''};

  global.opsScannerSetTracks = json => {
    let list;
    try { list = JSON.parse(json); } catch (_) { return; }
    const seen = new Set();
    for (const t of list) {
      seen.add(t.id);
      overlay.targets.set(t.id, t);
    }
    for (const id of [...overlay.targets.keys()]) if (!seen.has(id)) overlay.targets.delete(id);
    startOverlayLoop();
  };

  const hexToRgb = hex => {
    const n = parseInt(hex.replace('#', ''), 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  };

  const roundedQuad = (ctx, q, radius) => {
    ctx.beginPath();
    for (let i = 0; i < 4; i++) {
      const prev = q[(i + 3) % 4], cur = q[i], next = q[(i + 1) % 4];
      const d1 = Math.hypot(prev[0] - cur[0], prev[1] - cur[1]) || 1;
      const d2 = Math.hypot(next[0] - cur[0], next[1] - cur[1]) || 1;
      const r = Math.min(radius, d1 / 3, d2 / 3);
      const a = [cur[0] + (prev[0] - cur[0]) / d1 * r, cur[1] + (prev[1] - cur[1]) / d1 * r];
      const b = [cur[0] + (next[0] - cur[0]) / d2 * r, cur[1] + (next[1] - cur[1]) / d2 * r];
      if (i === 0) ctx.moveTo(a[0], a[1]); else ctx.lineTo(a[0], a[1]);
      ctx.quadraticCurveTo(cur[0], cur[1], b[0], b[1]);
    }
    ctx.closePath();
  };

  const inflate = (q, by) => {
    const cx = (q[0][0] + q[1][0] + q[2][0] + q[3][0]) / 4, cy = (q[0][1] + q[1][1] + q[2][1] + q[3][1]) / 4;
    return q.map(([x, y]) => { const d = Math.hypot(x - cx, y - cy) || 1; return [x + (x - cx) / d * by, y + (y - cy) / d * by]; });
  };

  function startOverlayLoop() {
    if (overlay.raf) return;
    overlay.last = 0;
    overlay.raf = requestAnimationFrame(drawOverlay);
  }

  function drawOverlay(time) {
    overlay.raf = 0;
    const video = overlay.video;
    const canvas = video?.parentElement?.querySelector('canvas.ops-scan-overlay');
    if (!canvas || !states.get(video)) { overlay.shown.clear(); return; }
    const dt = overlay.last ? Math.min(0.1, (time - overlay.last) / 1000) : 1 / 60;
    overlay.last = time;
    const dpr = global.devicePixelRatio || 1;
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    const follow = 1 - Math.exp(-dt / 0.05);
    const fade = 1 - Math.exp(-dt / 0.09);
    let busy = false;
    for (const [id, t] of overlay.targets) {
      let c = overlay.shown.get(id);
      if (!c) { c = {quad: t.quad.map(p => [...p]), rgb: hexToRgb(t.color), alpha: 0, pulse: 0, label: t.label}; overlay.shown.set(id, c); }
      c.target = t;
    }
    for (const [id, c] of overlay.shown) {
      const t = overlay.targets.get(id);
      const visible = !!t;
      if (t) {
        for (let i = 0; i < 4; i++) {
          c.quad[i][0] += (t.quad[i][0] - c.quad[i][0]) * follow;
          c.quad[i][1] += (t.quad[i][1] - c.quad[i][1]) * follow;
          if (Math.abs(t.quad[i][0] - c.quad[i][0]) + Math.abs(t.quad[i][1] - c.quad[i][1]) > 0.5) busy = true;
        }
        const rgb = hexToRgb(t.color);
        for (let k = 0; k < 3; k++) c.rgb[k] += (rgb[k] - c.rgb[k]) * fade;
        if (t.label !== c.label) { if (!t.reading) c.pulse = 1; c.label = t.label; }
        c.reading = t.reading;
      }
      c.alpha += ((visible ? 1 : 0) - c.alpha) * fade;
      if (Math.abs((visible ? 1 : 0) - c.alpha) > 0.02) busy = true;
      if (!visible && c.alpha < 0.02) { overlay.shown.delete(id); continue; }
      if (c.pulse > 0) { c.pulse = Math.max(0, c.pulse - dt / 0.45); busy = true; }
      const color = a => `rgba(${c.rgb[0] | 0},${c.rgb[1] | 0},${c.rgb[2] | 0},${a})`;
      const q = inflate(c.quad, 7);
      ctx.lineJoin = 'round';
      roundedQuad(ctx, q, 8);
      ctx.fillStyle = color((c.reading ? 0.06 : 0.16) * c.alpha);
      ctx.fill();
      ctx.lineWidth = c.reading ? 2 : 3;
      ctx.strokeStyle = color((c.reading ? 0.75 : 1) * c.alpha);
      ctx.stroke();
      if (c.pulse > 0) {
        roundedQuad(ctx, inflate(q, 14 * (1 - c.pulse)), 10);
        ctx.lineWidth = 3;
        ctx.strokeStyle = color(0.7 * c.pulse * c.alpha);
        ctx.stroke();
      }
      // Etiqueta por cima do código (ou por baixo, junto ao topo).
      ctx.font = '600 12px system-ui, Roboto, sans-serif';
      const text = c.label || '';
      const tw = ctx.measureText(text).width + 16, th = 22;
      const top = Math.min(...q.map(p => p[1])), bottom = Math.max(...q.map(p => p[1]));
      const cx = q.reduce((sum, p) => sum + p[0], 0) / 4;
      let x = Math.max(4, Math.min(w - tw - 4, cx - tw / 2));
      let y = top - th - 6;
      if (y < 60) y = bottom + 6;
      ctx.beginPath();
      ctx.roundRect ? ctx.roundRect(x, y, tw, th, th / 2) : ctx.rect(x, y, tw, th);
      ctx.fillStyle = c.reading ? `rgba(0,0,0,${0.55 * c.alpha})` : color(c.alpha);
      ctx.fill();
      ctx.fillStyle = c.reading ? `rgba(255,255,255,${c.alpha})` : `rgba(14,26,22,${c.alpha})`;
      ctx.textBaseline = 'middle';
      ctx.fillText(text, x + 8, y + th / 2 + 0.5);
    }
    if (overlay.stats) {
      ctx.font = '500 10px system-ui, Roboto, sans-serif';
      ctx.fillStyle = 'rgba(255,255,255,0.55)';
      ctx.textBaseline = 'alphabetic';
      ctx.fillText(overlay.stats, 8, h - 8);
    }
    // Continua enquanto houver movimento; o texto de estado mantém-se a 4/s.
    if (busy || overlay.shown.size) overlay.raf = requestAnimationFrame(drawOverlay);
    else setTimeout(startOverlayLoop, 250);
  }

  if (typeof module !== 'undefined') module.exports = {roi, normalize, normalizeNative, visibleRegion, resumeIfPaused};
})(globalThis);
