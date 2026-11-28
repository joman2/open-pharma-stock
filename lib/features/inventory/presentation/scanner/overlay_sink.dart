// SPDX-License-Identifier: GPL-3.0-or-later
// Envia as molduras para o browser (web), que as desenha por cima do vídeo.
// Noutras plataformas não faz nada (lá desenha o [ScanOverlay] do Flutter).
export 'overlay_sink_stub.dart'
    if (dart.library.js_interop) 'overlay_sink_web.dart';
