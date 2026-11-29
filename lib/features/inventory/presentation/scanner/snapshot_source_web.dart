// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:js_interop';

@JS('opsScannerSnapshot')
external JSString? _snapshot();

List<int>? takeScannerSnapshot() {
  try {
    final dataUrl = _snapshot()?.toDart ?? '';
    final comma = dataUrl.indexOf(',');
    if (!dataUrl.startsWith('data:image/jpeg') || comma < 0) return null;
    return base64Decode(dataUrl.substring(comma + 1));
  } catch (_) {
    return null;
  }
}
