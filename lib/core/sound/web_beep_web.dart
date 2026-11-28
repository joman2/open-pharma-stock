// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';

@JS('opsBeep')
external JSBoolean? _beep(JSString kind);

/// true se o browser tocou o bip.
bool webBeep(String kind) {
  try {
    return _beep(kind.toJS)?.toDart ?? false;
  } catch (_) {
    return false;
  }
}
