(() => {
  let promptEvent = null;
  let installed = window.matchMedia('(display-mode: standalone), (display-mode: fullscreen)').matches || navigator.standalone === true;
  window.addEventListener('beforeinstallprompt', event => { event.preventDefault(); promptEvent = event; });
  window.addEventListener('appinstalled', () => { installed = true; promptEvent = null; });
  const fallback = () => /iphone|ipad|ipod/i.test(navigator.userAgent) ? 'manual-ios' : 'manual-browser';
  window.opsPwaInstallStatus = () => installed ? 'installed' : promptEvent ? 'available' : fallback();
  window.opsPwaPrompt = async () => {
    if (installed || !promptEvent) return window.opsPwaInstallStatus();
    const event = promptEvent;
    promptEvent = null;
    await event.prompt();
    await event.userChoice;
    return window.opsPwaInstallStatus();
  };
})();
