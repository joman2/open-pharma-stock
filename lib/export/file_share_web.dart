// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';

import 'file_share.dart';

@JS('opsCanShareFiles')
external JSBoolean? _canShare();

@JS('opsShareFile')
external JSPromise<JSString> _share(
  JSString name,
  JSString content,
  JSString mime,
);

bool canShareFiles() {
  try {
    return _canShare()?.toDart ?? false;
  } catch (_) {
    return false;
  }
}

Future<ShareOutcome> shareTextFile(
  String name,
  String content,
  String mimeType,
) async {
  try {
    final result = (await _share(
      name.toJS,
      content.toJS,
      mimeType.toJS,
    ).toDart).toDart;
    return switch (result) {
      'ok' => ShareOutcome.shared,
      'cancelled' => ShareOutcome.cancelled,
      'unsupported' => ShareOutcome.unsupported,
      _ => ShareOutcome.failed,
    };
  } catch (_) {
    return ShareOutcome.failed;
  }
}
