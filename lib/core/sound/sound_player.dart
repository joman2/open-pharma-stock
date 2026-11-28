// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:audioplayers/audioplayers.dart';

import 'web_beep.dart';

/// Bip de leitura. No browser usa o som gerado pelo bridge (funciona em
/// telemóveis que bloqueiam áudio fora de um toque); noutras plataformas
/// toca o ficheiro.
class SoundPlayer {
  SoundPlayer({AudioPlayer? player}) : _player = player;

  AudioPlayer? _player;

  Future<void> playScanAccepted() async {
    if (webBeep('ok')) return;
    await (_player ??= AudioPlayer()).play(AssetSource('sounds/scan_beep.wav'));
  }

  Future<void> playScanError() async {
    if (webBeep('error')) return;
  }

  Future<void> dispose() async {
    await _player?.dispose();
  }
}
