// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:js_interop';

@JS('opsScannerSnapshot')
external JSPromise<JSString?> _snapshot(JSNumber frames);

Future<List<int>?> takeScannerSnapshot({bool instant = false}) async {
  try {
    final dataUrl =
        (await _snapshot((instant ? 1 : 6).toJS).toDart)?.toDart ?? '';
    final comma = dataUrl.indexOf(',');
    if (!dataUrl.startsWith('data:image/jpeg') || comma < 0) return null;
    return base64Decode(dataUrl.substring(comma + 1));
  } catch (_) {
    return null;
  }
}
