// SPDX-License-Identifier: GPL-3.0-or-later
//
// Foto pequena do que a câmara mostra (modo de verificação). Só no web;
// noutras plataformas devolve null.
import 'snapshot_source_stub.dart'
    if (dart.library.js_interop) 'snapshot_source_web.dart'
    as impl;

/// JPEG da imagem mais nítida da câmara no próximo meio segundo, ou null.
Future<List<int>?> takeScannerSnapshot() => impl.takeScannerSnapshot();
