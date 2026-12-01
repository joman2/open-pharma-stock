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
  let lastVideo = null;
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

  // Telemóveis com várias câmaras atrás (Samsung, etc.): a "environment"
  // pode ser a grande-angular, que não foca de perto. Escolhe a principal:
  // nas etiquetas "camera2 N, facing back" é a de número mais baixo; evita
  // grande-angular/tele/macro quando há alternativa.
  const pickMainBackCamera = devices => {
    const back = devices.filter(d => /back|rear|traseir|environment/i.test(d.label || ''));
    if (back.length < 2) return null;
    const plain = back.filter(d => !/ultra|wide|tele|depth|macro|grande|angular/i.test(d.label));
    const pool = plain.length ? plain : back;
    const number = d => { const m = /camera2?\s*(\d+)/i.exec(d.label); return m ? Number(m[1]) : 999; };
    return [...pool].sort((a, b) => number(a) - number(b))[0];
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
    clearInterval(s.focusTimer);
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
    const s = {
      active: true, stream: null, timer: 0, worker: null, reject: null, resume: null, lastCount: 0,
      detector: null, track: null, torch: false, torchOn: false, constraints: {}, focus: '',
      frames: [], decodeMs: 0, zxingWins: 0, checks: 0, nativeSeenAt: 0, dmSeenAt: 0, configured: false,
    };
    states.set(video, s);
    lastVideo = video;
    const current = () => s.active && states.get(video) === s;
    const cancelled = stream => { stream?.getTracks().forEach(t => t.stop()); throw new Error('Camera start cancelled.'); };
    try {
      const quality = {width: {ideal: 1920}, height: {ideal: 1080}, frameRate: {ideal: 30}};
      const open = video => navigator.mediaDevices.getUserMedia({audio: false, video: {...video, ...quality}});
      let stream = await open({facingMode: {ideal: 'environment'}});
      if (!current()) cancelled(stream);
      // Trocar para a câmara traseira principal. Muitos Android (Samsung)
      // não abrem duas câmaras ao mesmo tempo: fecha primeiro, abre depois,
      // e se falhar volta à câmara "environment".
      try {
        const devices = (await navigator.mediaDevices.enumerateDevices()).filter(d => d.kind === 'videoinput');
        const main = pickMainBackCamera(devices);
        const currentId = stream.getVideoTracks()[0]?.getSettings?.().deviceId;
        if (main?.deviceId && main.deviceId !== currentId) {
          stream.getTracks().forEach(t => t.stop());
          try {
            stream = await open({deviceId: {exact: main.deviceId}});
          } catch (error) {
            console.warn('Main back camera failed, using the default one:', error.message);
            stream = await open({facingMode: {ideal: 'environment'}});
          }
        }
      } catch (error) {
        console.warn('Could not choose the main back camera:', error.message);
      }
      if (!current()) cancelled(stream);
      s.stream = stream;
      s.track = stream.getVideoTracks()[0] || null;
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
      // Foco e lanterna: o Samsung só os anuncia com imagens a correr, por
      // isso configura-se agora e outra vez depois da primeira leitura.
      await configureTrack(s);

      s.detector = await createNativeDetector(wanted);
      const canvas = document.createElement('canvas');
      const context = canvas.getContext('2d', {willReadFrequently: true});
      const dropWorker = () => { try { s.worker?.terminate(); } catch (_) {} s.worker = null; };

      const decodeZxing = async (w, h, region, onlyFormats) => {
        const scale = Math.min(1, ZXING_MAX_SIDE / Math.max(region.w, region.h));
        const dw = Math.max(1, Math.round(region.w * scale)), dh = Math.max(1, Math.round(region.h * scale));
        if (canvas.width !== dw) canvas.width = dw;
        if (canvas.height !== dh) canvas.height = dh;
        context.drawImage(video, region.x, region.y, region.w, region.h, 0, 0, dw, dh);
        const pixels = context.getImageData(0, 0, dw, dh);
        const worker = s.worker ??= new Worker('/scanner_decode_worker.js');
        const formats = (onlyFormats || wanted.map(n => zxingFormats[n])).filter(Boolean);
        const results = await new Promise((resolve, reject) => {
          // Um worker que morreu não responde: ao fim de 3 s recomeça-se.
          const timeout = setTimeout(() => { dropWorker(); s.reject = null; reject(new Error('ZXing worker timed out.')); }, 3000);
          const done = fn => value => { clearTimeout(timeout); s.reject = null; fn(value); };
          s.reject = done(reject);
          worker.onmessage = e => e.data.error ? done(reject)(new Error(e.data.error)) : done(resolve)(e.data.results);
          worker.onerror = e => { dropWorker(); done(reject)(new Error(e.message || 'ZXing worker error.')); };
          worker.postMessage({buffer: pixels.data.buffer, width: dw, height: dh, maxSymbols: 8, formats}, [pixels.data.buffer]);
        });
        return results.map(r => normalize(r, w, h, {x: region.x, y: region.y, scaleX: region.w / dw, scaleY: region.h / dh})).filter(Boolean);
      };

      const nextFrame = () => new Promise(resolve => {
        // requestVideoFrameCallback não dispara com o vídeo escondido ou
        // parado: nunca esperar mais de 250 ms por ele.
        const timer = setTimeout(resolve, 250);
        if (video.requestVideoFrameCallback) video.requestVideoFrameCallback(() => { clearTimeout(timer); resolve(); });
      });

      const schedule = startedAt => {
        if (!current()) return;
        const wait = Math.max(0, MIN_INTERVAL_MS - (performance.now() - startedAt));
        s.timer = setTimeout(async () => {
          if (!current()) return;
          await nextFrame();
          decode();
        }, wait);
      };

      const merge = (base, extra) => {
        const out = [...base];
        for (const c of extra) if (!out.some(o => o.rawValue === c.rawValue)) out.push(c);
        return out;
      };

      const decodeNative = async (w, h, region, startedAt) => {
        const found = await s.detector.detect(video);
        let codes = found.map(c => normalizeNative(c, w, h)).filter(Boolean).filter(c => insideRegion(c, region));
        if (codes.length) { s.nativeSeenAt = startedAt; s.zxingWins = 0; }
        if (codes.some(c => c.format === 'DataMatrix')) s.dmSeenAt = startedAt;
        const quiet = startedAt - s.nativeSeenAt > 800;
        const noDataMatrix = startedAt - s.dmSeenAt > 800;
        if ((quiet || noDataMatrix) && ++s.checks % 3 === 0) {
          // O leitor nativo às vezes não vê nada (sem erro) ou falha os Data
          // Matrix pequenos ao lado de um código de barras: o ZXing confirma.
          const backup = await decodeZxing(w, h, region, codes.length ? ['DataMatrix'] : null);
          if (backup.length) {
            codes = merge(codes, backup);
            if (quiet && ++s.zxingWins >= 2) {
              console.warn('Native barcode detector finds nothing here; switching to ZXing.');
              s.detector = null;
            }
          }
        }
        return codes;
      };

      const decode = async () => {
        if (!current()) return;
        const startedAt = performance.now();
        try {
          if (video.paused) { resumeIfPaused(video, current); return; }
          const w = video.videoWidth, h = video.videoHeight;
          if (w > 0 && !document.hidden) {
            const region = visibleRegion(w, h, video.clientWidth || w, video.clientHeight || h);
            let codes;
            if (s.detector) {
              try {
                codes = await decodeNative(w, h, region, startedAt);
              } catch (error) {
                console.warn('Native barcode detector failed, using ZXing:', error.message);
                s.detector = null;
                codes = await decodeZxing(w, h, region);
              }
            } else {
              codes = await decodeZxing(w, h, region);
            }
            if (!s.configured) {
              s.configured = true;
              await configureTrack(s);
            }
            // Todas as imagens são enviadas (vazias também), para a app tirar
            // as molduras logo que os códigos saem de vista.
            if (current()) {
              overlay.frameAt = performance.now();
              callback(JSON.stringify({videoWidth: w, videoHeight: h, engine: s.detector ? 'native' : 'zxing', torch: s.torch, codes}));
            }
            s.lastCount = codes.length;
            const now = performance.now();
            s.decodeMs = s.decodeMs * 0.8 + (now - startedAt) * 0.2;
            s.frames.push(now);
            while (s.frames.length && now - s.frames[0] > 1000) s.frames.shift();
            overlay.stats = [s.detector ? 'nativo' : 'zxing', `${s.frames.length}/s`, `${Math.round(s.decodeMs)} ms`, s.focus].filter(Boolean).join(' · ');
            overlay.latencyMs = s.decodeMs + 16;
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

  // Aplica foco e lanterna juntos: nalguns Chrome cada applyConstraints
  // substitui o anterior, e o refoco periódico apagaria a lanterna.
  const applyTrackConstraints = s =>
    s.track.applyConstraints({advanced: [s.constraints]}).catch(error => console.warn('Camera constraints rejected:', error.message));

  const configureTrack = async s => {
    const track = s.track;
    if (!track) return;
    let caps = {};
    try { caps = track.getCapabilities?.() || {}; } catch (_) {}
    s.torch = !!caps.torch;
    const modes = caps.focusMode || [];
    clearInterval(s.focusTimer);
    if (modes.includes('continuous')) {
      s.constraints.focusMode = 'continuous';
      s.focus = 'foco contínuo';
      await applyTrackConstraints(s);
    } else if (modes.includes('single-shot')) {
      s.constraints.focusMode = 'single-shot';
      s.focus = 'foco periódico';
      await applyTrackConstraints(s);
      s.focusTimer = setInterval(() => applyTrackConstraints(s), 2000);
    } else {
      delete s.constraints.focusMode;
      s.focus = modes.length ? 'foco fixo' : '';
    }
  };

  // ---------------------------------------------------------------------
  // Som da leitura gerado pelo browser (Web Audio). Os telemóveis (Samsung)
  // bloqueiam sons que não nascem de um toque: o primeiro toque na app
  // desbloqueia o áudio e daí em diante o bip toca sempre.
  // ---------------------------------------------------------------------
  let audioCtx = null;
  const unlockAudio = () => {
    try {
      const Ctx = global.AudioContext || global.webkitAudioContext;
      if (!Ctx) return;
      audioCtx ??= new Ctx();
      if (audioCtx.state === 'suspended') audioCtx.resume();
    } catch (_) {}
  };
  for (const type of ['pointerdown', 'touchend', 'keydown']) {
    global.document?.addEventListener(type, unlockAudio, {capture: true, passive: true});
  }
  // Modo de verificação: JPEG pequeno do que se vê no ecrã (a parte visível
  // do vídeo), para saber depois que caixa deu cada leitura. Síncrono e
  // barato: um drawImage reduzido a ~360 px de largura (~15 kB).
  // Teclado no Android: o Flutter só volta a medir o ecrã quando recebe um
  // "resize". Se o teclado acaba de fechar a meio da animação (ou depois de
  // a gaveta fechar), fica o espaço vazio onde ele estava. Depois de cada
  // mudança, mede outra vez quando a animação já acabou; e se o ecrã voltou
  // ao tamanho todo com um campo ainda focado, tira-lhe o foco.
  (() => {
    const vv = global.visualViewport;
    if (!vv) return;
    let fullHeight = vv.height;
    let timers = [];
    let replaying = false;
    const replay = () => {
      replaying = true;
      try { vv.dispatchEvent(new Event('resize')); } finally { replaying = false; }
    };
    global.addEventListener?.('orientationchange', () => { fullHeight = 0; });
    vv.addEventListener('resize', () => {
      if (replaying) return;
      if (vv.height > fullHeight) fullHeight = vv.height;
      timers.forEach(clearTimeout);
      timers = [250, 700].map(ms => setTimeout(() => {
        const el = global.document.activeElement;
        const typing = el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA');
        const touch = global.matchMedia?.('(pointer: coarse)').matches;
        if (touch && typing && vv.height >= fullHeight - 60) el.blur();
        replay();
      }, ms));
    });
  })();

  // Foto da leitura (modo de verificação). No instante da leitura a mão
  // ainda costuma estar a mexer: tiram-se várias imagens durante ~0,6 s e
  // fica a mais nítida (maior variação do Laplaciano numa versão pequena
  // a cinzentos). 800 px no lado maior, ~60 kB.
  let probeCanvas = null;
  const sharpness = (source, region) => {
    const pw = 200, ph = Math.max(1, Math.round(200 * region.h / region.w));
    probeCanvas ??= global.document.createElement('canvas');
    probeCanvas.width = pw; probeCanvas.height = ph;
    const ctx = probeCanvas.getContext('2d', {willReadFrequently: true});
    ctx.drawImage(source, region.x, region.y, region.w, region.h, 0, 0, pw, ph);
    const px = ctx.getImageData(0, 0, pw, ph).data;
    const g = new Float32Array(pw * ph);
    for (let i = 0; i < g.length; i++) g[i] = px[i * 4] * 0.3 + px[i * 4 + 1] * 0.59 + px[i * 4 + 2] * 0.11;
    let sum = 0, sum2 = 0, n = 0;
    for (let y = 1; y < ph - 1; y++) {
      for (let x = 1; x < pw - 1; x++) {
        const i = y * pw + x;
        const lap = 4 * g[i] - g[i - 1] - g[i + 1] - g[i - pw] - g[i + pw];
        sum += lap; sum2 += lap * lap; n++;
      }
    }
    return n ? sum2 / n - (sum / n) ** 2 : 0;
  };
  // frames = 1: a imagem deste instante (a da leitura), para marcar o
  // código no sítio certo; mais imagens = a mais nítida (fotos guardadas).
  global.opsScannerSnapshot = async (frames = 6) => {
    const video = lastVideo;
    if (!video || !states.get(video)?.active || !video.videoWidth) return '';
    try {
      const w = video.videoWidth, h = video.videoHeight;
      const region = visibleRegion(w, h, video.clientWidth || w, video.clientHeight || h);
      const scale = Math.min(1, 800 / Math.max(region.w, region.h));
      const outW = Math.round(region.w * scale), outH = Math.round(region.h * scale);
      let best = null, bestScore = -1;
      for (let i = 0; i < frames; i++) {
        if (i > 0) await new Promise(resolve => setTimeout(resolve, 110));
        if (!states.get(video)?.active) break;
        const score = sharpness(video, region);
        if (score > bestScore) {
          bestScore = score;
          best ??= global.document.createElement('canvas');
          best.width = outW; best.height = outH;
          best.getContext('2d').drawImage(video, region.x, region.y, region.w, region.h, 0, 0, outW, outH);
        }
      }
      if (!best) return '';
      // toBlob comprime fora da linha principal: o ecrã não engasga.
      const blob = await new Promise(resolve => best.toBlob(resolve, 'image/jpeg', 0.82));
      if (!blob) return '';
      return await new Promise(resolve => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result || ''));
        reader.onerror = () => resolve('');
        reader.readAsDataURL(blob);
      });
    } catch (_) {
      return '';
    }
  };

  // Enviar o ficheiro exportado (email, WhatsApp, Drive...) pela folha de
  // partilha do telemóvel. Só onde o browser partilha ficheiros.
  global.opsCanShareFiles = () => {
    try {
      return !!global.navigator?.canShare?.({files: [new File(['x'], 'x.txt', {type: 'text/plain'})]});
    } catch (_) {
      return false;
    }
  };
  global.opsShareFile = async (name, content, mime) => {
    try {
      const file = new File([content], name, {type: mime});
      if (!global.navigator?.canShare?.({files: [file]})) return 'unsupported';
      await global.navigator.share({files: [file], title: name});
      return 'ok';
    } catch (error) {
      return error?.name === 'AbortError' ? 'cancelled' : 'failed';
    }
  };

  global.opsBeep = kind => {
    unlockAudio();
    if (!audioCtx || audioCtx.state !== 'running') return false;
    const t0 = audioCtx.currentTime;
    const tone = (freq, start, dur, volume = 0.3) => {
      const osc = audioCtx.createOscillator(), gain = audioCtx.createGain();
      osc.type = 'sine';
      osc.frequency.value = freq;
      gain.gain.setValueAtTime(0.0001, t0 + start);
      gain.gain.exponentialRampToValueAtTime(volume, t0 + start + 0.01);
      gain.gain.exponentialRampToValueAtTime(0.0001, t0 + start + dur);
      osc.connect(gain).connect(audioCtx.destination);
      osc.start(t0 + start);
      osc.stop(t0 + start + dur + 0.02);
    };
    if (kind === 'error') { tone(330, 0, 0.12); tone(250, 0.16, 0.16); }
    else tone(1760, 0, 0.09);
    return true;
  };

  // A zona analisada é a parte visível do vídeo; a janela da app é ignorada.
  global.opsScannerSetWindow = () => {};

  // Lanterna: devolve o estado real (true/false) ou null se não houver luz.
  global.opsScannerSetTorch = async (video, on) => {
    const s = states.get(video);
    const track = s?.track;
    if (!track) return null;
    try {
      let caps = track.getCapabilities?.() || {};
      if (!caps.torch && 'ImageCapture' in global) {
        // Truque conhecido no Android: perguntar as capacidades de foto
        // "acorda" a câmara e a luz passa a aparecer.
        try { await new global.ImageCapture(track).getPhotoCapabilities(); } catch (_) {}
        caps = track.getCapabilities?.() || {};
      }
      if (!caps.torch) { s.torch = false; return null; }
      s.torch = true;
      s.constraints.torch = !!on;
      await track.applyConstraints({advanced: [s.constraints]});
      const settings = track.getSettings?.() || {};
      const real = 'torch' in settings ? settings.torch === !!on : true;
      s.torchOn = real ? !!on : !on;
      return s.torchOn;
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
    // Tempo da imagem a que estas posições pertencem (não o do envio: a
    // app também reenvia quando só muda a cor ou a etiqueta).
    const now = overlay.frameAt || performance.now();
    for (const t of list) {
      seen.add(t.id);
      t.at = now;
      t.rect = rectFromQuad(t.quad);
      // Velocidade do código (px/s), para desenhar onde ele já está agora e
      // não onde estava quando a imagem foi lida.
      const prev = overlay.targets.get(t.id);
      t.vx = 0; t.vy = 0;
      if (prev && prev.at === now) {
        // Mesma imagem (só mudou o estado): mantém a velocidade.
        t.vx = prev.vx || 0; t.vy = prev.vy || 0;
      } else if (prev) {
        const dt = Math.max(0.03, (now - prev.at) / 1000);
        const vx = (t.rect.cx - prev.rect.cx) / dt, vy = (t.rect.cy - prev.rect.cy) / dt;
        const jump = Math.hypot(t.rect.cx - prev.rect.cx, t.rect.cy - prev.rect.cy) > Math.max(t.rect.w, t.rect.h) * 1.5;
        t.vx = jump ? 0 : vx * 0.6 + (prev.vx || 0) * 0.4;
        t.vy = jump ? 0 : vy * 0.6 + (prev.vy || 0) * 0.4;
      }
      overlay.targets.set(t.id, t);
    }
    for (const id of [...overlay.targets.keys()]) if (!seen.has(id)) overlay.targets.delete(id);
    startOverlayLoop();
  };

  const hexToRgb = hex => {
    const n = parseInt(hex.replace('#', ''), 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  };

  // Retângulo orientado (centro, largura, altura, ângulo) a partir dos 4
  // cantos. A moldura é sempre um retângulo: cantos com ruído deixam de a
  // deformar (losangos), e o ângulo fica entre -90° e 90° (sem piruetas).
  const rectFromQuad = q => {
    const cx = (q[0][0] + q[1][0] + q[2][0] + q[3][0]) / 4;
    const cy = (q[0][1] + q[1][1] + q[2][1] + q[3][1]) / 4;
    const top = [q[1][0] - q[0][0], q[1][1] - q[0][1]];
    const bottom = [q[2][0] - q[3][0], q[2][1] - q[3][1]];
    let angle = Math.atan2(top[1] + bottom[1], top[0] + bottom[0]);
    if (angle > Math.PI / 2) angle -= Math.PI;
    if (angle <= -Math.PI / 2) angle += Math.PI;
    const w = (Math.hypot(...top) + Math.hypot(...bottom)) / 2;
    const h = (Math.hypot(q[3][0] - q[0][0], q[3][1] - q[0][1]) + Math.hypot(q[2][0] - q[1][0], q[2][1] - q[1][1])) / 2;
    return {cx, cy, w, h, angle};
  };

  const angleDelta = (from, to) => {
    let d = to - from;
    while (d > Math.PI / 2) d -= Math.PI;
    while (d <= -Math.PI / 2) d += Math.PI;
    return d;
  };

  const rectPath = (ctx, r, pad, radius) => {
    ctx.save();
    ctx.translate(r.cx, r.cy);
    ctx.rotate(r.angle);
    ctx.beginPath();
    const w = r.w + pad * 2, h = r.h + pad * 2;
    if (ctx.roundRect) ctx.roundRect(-w / 2, -h / 2, w, h, Math.min(radius, w / 3, h / 3));
    else ctx.rect(-w / 2, -h / 2, w, h);
    ctx.restore();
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
    const follow = 1 - Math.exp(-dt / 0.045);
    // Atraso da leitura (s): a moldura adianta-se esse tempo no movimento.
    const latency = Math.min(0.2, (overlay.latencyMs || 60) / 1000);
    const resize = 1 - Math.exp(-dt / 0.12);
    const fade = 1 - Math.exp(-dt / 0.09);
    const now = performance.now();
    let busy = false;
    // Segurança: um alvo sem notícias há 700 ms já não está à vista.
    for (const [id, t] of overlay.targets) if (now - t.at > 700) overlay.targets.delete(id);
    for (const [id, t] of overlay.targets) {
      if (!overlay.shown.has(id)) overlay.shown.set(id, {rect: {...t.rect}, rgb: hexToRgb(t.color), alpha: 0, pulse: 0, label: t.label, reading: t.reading});
    }
    for (const [id, c] of overlay.shown) {
      const t = overlay.targets.get(id);
      const visible = !!t;
      if (t) {
        const r = c.rect, g = t.rect;
        const ahead = Math.min(0.25, (now - t.at) / 1000 + latency);
        const gx = g.cx + (t.vx || 0) * ahead, gy = g.cy + (t.vy || 0) * ahead;
        const dx = gx - r.cx, dy = gy - r.cy;
        r.cx += dx * follow;
        r.cy += dy * follow;
        r.w += (g.w - r.w) * resize;
        r.h += (g.h - r.h) * resize;
        const da = angleDelta(r.angle, g.angle);
        if (Math.abs(da) > 0.03) r.angle += da * resize;
        if (Math.abs(dx) + Math.abs(dy) > 0.5 || Math.abs(g.w - r.w) + Math.abs(g.h - r.h) > 0.5) busy = true;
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
      const r = c.rect;
      rectPath(ctx, r, 7, 8);
      ctx.fillStyle = color((c.reading ? 0.06 : 0.16) * c.alpha);
      ctx.fill();
      ctx.lineWidth = c.reading ? 2 : 3;
      ctx.strokeStyle = color((c.reading ? 0.75 : 1) * c.alpha);
      ctx.stroke();
      if (c.pulse > 0) {
        rectPath(ctx, r, 7 + 14 * (1 - c.pulse), 10);
        ctx.lineWidth = 3;
        ctx.strokeStyle = color(0.7 * c.pulse * c.alpha);
        ctx.stroke();
      }
      const halfH = (Math.abs(r.w * Math.sin(r.angle)) + Math.abs(r.h * Math.cos(r.angle))) / 2 + 7;
      const q = [[r.cx, r.cy - halfH], [r.cx, r.cy + halfH]];
      // Etiqueta por cima do código (ou por baixo, junto ao topo).
      ctx.font = '600 12px system-ui, Roboto, sans-serif';
      const text = c.label || '';
      const tw = ctx.measureText(text).width + 16, th = 22;
      const top = q[0][1], bottom = q[1][1];
      const cx = r.cx;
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

  if (typeof module !== 'undefined') module.exports = {roi, normalize, normalizeNative, visibleRegion, resumeIfPaused, rectFromQuad, pickMainBackCamera};
})(globalThis);
