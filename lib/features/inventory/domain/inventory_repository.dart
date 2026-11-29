import '../../../core/gs1/scan_normalizer.dart';
import 'models.dart';

abstract class InventoryRepository {
  Future<InventorySession> createSession(
    String name, {
    bool barcodeQuantityPromptEnabled = false,
  });
  Future<List<InventorySession>> listSessions();
  Future<InventorySession?> getSession(String sessionId);
  Future<InventorySession> updateSessionBarcodeQuantityPrompt(
    String sessionId,
    bool enabled,
  );
  Future<void> deleteSession(String sessionId);

  Future<RegisterScanResult> registerScan({
    required String sessionId,
    required String raw,
    String? formatHint,
  });

  /// Produto onde a leitura fica: o NN lido no código de barras junta-se ao
  /// GTIN do DataMatrix que traz esse NN (AI 714), se já foi lido.
  Future<NormalizedScan> resolveProduct({
    required String sessionId,
    required String raw,
    String? formatHint,
  });
  Future<void> saveSnapshot({
    required String eventId,
    required String sessionId,
    List<int>? jpeg,
    String seenWith = '',
  });
  Future<ScanSnapshot?> getSnapshot(String eventId);

  /// Quantas fotos de leituras há e quanto ocupam (bytes), em todos os
  /// inventários.
  Future<({int count, int bytes})> snapshotUsage();

  /// Apaga todas as fotos de leituras (as leituras ficam). Devolve quantas.
  Future<int> deleteAllSnapshots();
  Future<List<InventoryItem>> listItems(String sessionId);
  Future<List<ScanEvent>> listEventsForSession(String sessionId);
  Future<List<ScanEvent>> listRecentEvents(String sessionId, {int limit = 50});
  Future<List<ScanEvent>> listEventsForProduct(
    String sessionId,
    String productCode,
  );
  Future<bool> deleteEvent(String eventId);
  Future<int> deleteRecentEvents(
    String sessionId,
    String productCode, {
    int count = 1,
  });
  Future<int> deleteAllEventsForProduct(String sessionId, String productCode);
}
