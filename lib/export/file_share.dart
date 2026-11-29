// SPDX-License-Identifier: GPL-3.0-or-later
//
// Enviar o ficheiro pela folha de partilha do telemóvel (web).
export 'file_share_stub.dart'
    if (dart.library.js_interop) 'file_share_web.dart';

enum ShareOutcome { shared, cancelled, unsupported, failed }
