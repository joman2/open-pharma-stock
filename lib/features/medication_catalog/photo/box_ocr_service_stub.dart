import 'box_ocr_service.dart';

class _Stub implements BoxOcrService {
  @override
  Future<String> pickAndRecognize({void Function(String status)? onProgress}) =>
      Future.error(UnsupportedError('OCR de caixa disponível na versão web.'));

  @override
  Future<void> cancel() async {}
}

BoxOcrService createService() => _Stub();
