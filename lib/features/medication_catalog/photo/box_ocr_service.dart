import 'box_ocr_service_stub.dart'
    if (dart.library.js_interop) 'box_ocr_service_web.dart';

abstract class BoxOcrService {
  Future<String> pickAndRecognize({void Function(String status)? onProgress});

  Future<void> cancel();
}

BoxOcrService createBoxOcrService() => createService();
