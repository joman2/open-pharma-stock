// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';

@JS('opsScannerSetTracks')
external void _setTracks(JSString json);

const bool overlayDrawnByBrowser = true;

void pushOverlayTracks(String json) {
  try {
    _setTracks(json.toJS);
  } catch (_) {
    // O bridge ainda não carregou: a próxima leitura volta a enviar.
  }
}
