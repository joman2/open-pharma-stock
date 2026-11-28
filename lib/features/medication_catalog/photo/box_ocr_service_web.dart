@JS()
library;

import 'dart:js_interop';
import 'box_ocr_service.dart';

@JS('openPharmaBoxOcrPick')
external JSPromise<JSString> _pick(JSFunction onProgress);

@JS('openPharmaBoxOcrCancel')
external void _cancel();

class _Web implements BoxOcrService {
  @override
  Future<String> pickAndRecognize({void Function(String status)? onProgress}) {
    final callback = ((JSString status) {
      onProgress?.call(status.toDart);
    }).toJS;
    return _pick(callback).toDart.then((value) => value.toDart);
  }

  @override
  Future<void> cancel() async => _cancel();
}

BoxOcrService createService() => _Web();
