(() => {
  const MAX_FILE_BYTES = 20 * 1024 * 1024;
  const MAX_IMAGE_DIMENSION = 2048;
  const OCR_TIMEOUT_MS = 60 * 1000;
  let activeJob = null;

  const cancellationError = () => {
    const error = new Error('Seleção ou identificação cancelada.');
    error.code = 'OCR_CANCELLED';
    return error;
  };
  const report = (job, status) => {
    if (activeJob === job && !job.cancelled) job.onProgress(status);
  };
  const ensureActive = job => {
    if (activeJob !== job || job.cancelled) throw cancellationError();
  };
  const terminateWorker = async job => {
    job.hostCleanup?.();
    job.hostCleanup = null;
    try { job.host?.contentWindow?.openPharmaOcrHostTerminate?.(); } catch (_) { /* frame may already be gone */ }
    job.host?.remove();
    job.host = null;
  };
  const clearJob = job => {
    clearTimeout(job.timeoutId);
    if (job.focusTimer) clearTimeout(job.focusTimer);
    if (job.focusHandler) window.removeEventListener('focus', job.focusHandler);
    job.input?.remove();
    job.input = null;
    if (job.objectUrl) URL.revokeObjectURL(job.objectUrl);
    job.objectUrl = null;
    if (activeJob === job) activeJob = null;
  };
  const cancelJob = (job, error = cancellationError()) => {
    if (!job || job.settled) return;
    job.cancelled = true;
    job.settled = true;
    clearJob(job);
    void terminateWorker(job);
    job.reject(error);
  };
  const createJob = (resolve, reject, onProgress) => ({
    resolve,
    reject,
    onProgress: typeof onProgress === 'function' ? onProgress : () => {},
    input: null,
    host: null,
    objectUrl: null,
    focusTimer: null,
    focusHandler: null,
    timeoutId: null,
    cancelled: false,
    settled: false,
  });


  const decodeImage = async (file, job) => {
    report(job, 'A preparar fotografia…');
    if ('createImageBitmap' in window) {
      const bitmap = await createImageBitmap(file);
      if (activeJob !== job || job.cancelled) {
        bitmap.close();
        throw cancellationError();
      }
      return {
        width: bitmap.width,
        height: bitmap.height,
        draw: (context, width, height) => context.drawImage(bitmap, 0, 0, width, height),
        close: () => bitmap.close(),
      };
    }
    job.objectUrl = URL.createObjectURL(file);
    const image = await new Promise((resolve, reject) => {
      const element = new Image();
      element.onload = () => resolve(element);
      element.onerror = () => reject(new Error('A fotografia não pôde ser lida.'));
      element.src = job.objectUrl;
    });
    ensureActive(job);
    return {
      width: image.naturalWidth,
      height: image.naturalHeight,
      draw: (context, width, height) => context.drawImage(image, 0, 0, width, height),
      close: () => {},
    };
  };

  const prepareImage = async (file, job) => {
    if (!file || file.size > MAX_FILE_BYTES) {
      throw new Error('A fotografia excede 20 MB. Escolha uma imagem menor.');
    }
    if (file.type && !file.type.startsWith('image/')) {
      throw new Error('O ficheiro escolhido não é uma imagem.');
    }
    const image = await decodeImage(file, job);
    try {
      const scale = Math.min(1, MAX_IMAGE_DIMENSION / Math.max(image.width, image.height));
      const width = Math.max(1, Math.round(image.width * scale));
      const height = Math.max(1, Math.round(image.height * scale));
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext('2d', { alpha: false });
      if (!context) throw new Error('Não foi possível preparar a fotografia.');
      image.draw(context, width, height);
      const blob = await new Promise((resolve, reject) => {
        canvas.toBlob(
          value => value ? resolve(value) : reject(new Error('Não foi possível preparar a fotografia.')),
          'image/jpeg',
          0.9,
        );
      });
      ensureActive(job);
      return { blob, previewDataUrl: canvas.toDataURL('image/jpeg', 0.82) };
    } finally {
      image.close();
      if (job.objectUrl) URL.revokeObjectURL(job.objectUrl);
      job.objectUrl = null;
    }
  };

  const progressLabel = message => {
    const progress = Number(message?.progress);
    const suffix = Number.isFinite(progress) && progress > 0 ? ` ${Math.round(progress * 100)}%` : '';
    switch (message?.status) {
      case 'loading tesseract core': return `A carregar motor local…${suffix}`;
      case 'initializing tesseract': return `A iniciar reconhecimento…${suffix}`;
      case 'loading language traineddata': return `A carregar português…${suffix}`;
      case 'initializing api': return `A preparar português…${suffix}`;
      case 'recognizing text': return `A reconhecer texto…${suffix}`;
      default: return 'A identificar a caixa…';
    }
  };

  const recognizeInHost = (blob, job) => new Promise((resolve, reject) => {
    const host = document.createElement('iframe');
    host.hidden = true;
    host.src = 'ocr/box_ocr_host.html';
    job.host = host;
    const onMessage = event => {
      if (event.origin !== location.origin || event.source !== host.contentWindow || event.data?.channel !== 'open-pharma-ocr-host') return;
      if (event.data.type === 'progress') return report(job, progressLabel(event.data.progress));
      window.removeEventListener('message', onMessage);
      job.hostCleanup = null;
      if (event.data.type === 'result') resolve(event.data.result);
      else reject(new Error(event.data.message || 'Não foi possível identificar a caixa.'));
    };
    job.hostCleanup = () => { window.removeEventListener('message', onMessage); reject(cancellationError()); };
    window.addEventListener('message', onMessage);
    host.onload = () => {
      if (job.cancelled) return;
      host.contentWindow.postMessage({ channel: 'open-pharma-ocr-parent', type: 'recognize', blob }, location.origin);
    };
    document.body.append(host);
  });

  const recognize = async (file, job) => {
    const prepared = await prepareImage(file, job);
    report(job, 'A carregar reconhecimento local…');
    const result = await recognizeInHost(prepared.blob, job);
    ensureActive(job);
    return JSON.stringify({
      text: result.text || '',
      confidence: result.confidence || 0,
      previewDataUrl: prepared.previewDataUrl,
    });
  };

  const startRecognition = async (file, job) => {
    job.timeoutId = setTimeout(() => {
      cancelJob(job, new Error('O reconhecimento excedeu 60 segundos e foi terminado.'));
    }, OCR_TIMEOUT_MS);
    try {
      const value = await recognize(file, job);
      if (job.settled) return;
      job.settled = true;
      await terminateWorker(job);
      clearJob(job);
      job.resolve(value);
    } catch (error) {
      if (job.settled) return;
      job.settled = true;
      await terminateWorker(job);
      clearJob(job);
      job.reject(error);
    }
  };

  window.openPharmaBoxOcr = file => new Promise((resolve, reject) => {
    if (activeJob) return reject(new Error('Já existe uma identificação em curso.'));
    const job = createJob(resolve, reject);
    activeJob = job;
    void startRecognition(file, job);
  });

  window.openPharmaBoxOcrPick = onProgress => new Promise((resolve, reject) => {
    if (activeJob) return reject(new Error('Já existe uma identificação em curso.'));
    const job = createJob(resolve, reject, onProgress);
    activeJob = job;
    const input = document.createElement('input');
    job.input = input;
    input.type = 'file';
    input.accept = 'image/*';
    input.capture = 'environment';
    input.oncancel = () => cancelJob(job);
    input.onchange = () => {
      const file = input.files?.[0];
      if (!file) return cancelJob(job);
      input.remove();
      job.input = null;
      void startRecognition(file, job);
    };
    const detectClosedPicker = () => {
      job.focusTimer = setTimeout(() => {
        if (activeJob === job && !job.settled && job.input && !input.files?.length) cancelJob(job);
      }, 500);
    };
    job.focusHandler = detectClosedPicker;
    window.addEventListener('focus', detectClosedPicker, { once: true });
    input.click();
  });

  window.openPharmaBoxOcrCancel = () => cancelJob(activeJob);
})();
