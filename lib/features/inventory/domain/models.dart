class InventorySession {
  const InventorySession({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.barcodeQuantityPromptEnabled,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool barcodeQuantityPromptEnabled;
}

class InventoryItem {
  const InventoryItem({
    required this.id,
    required this.sessionId,
    required this.productCode,
    required this.codeType,
    required this.qty,
    required this.lastScanAt,
  });

  final String id;
  final String sessionId;
  final String productCode;
  final String codeType;
  final int qty;
  final DateTime lastScanAt;
}

class ScanEvent {
  const ScanEvent({
    required this.id,
    required this.sessionId,
    required this.productCode,
    required this.codeType,
    required this.raw,
    required this.serialNumber,
    required this.lot,
    required this.expiry,
    required this.createdAt,
    required this.isDeleted,
  });

  final String id;
  final String sessionId;
  final String productCode;
  final String codeType;
  final String raw;
  final String? serialNumber;
  final String? lot;
  final DateTime? expiry;
  final DateTime createdAt;
  final bool isDeleted;
}

/// Foto e códigos vistos no momento de uma leitura (modo de verificação).
class ScanSnapshot {
  const ScanSnapshot({
    required this.eventId,
    required this.jpeg,
    required this.seenWith,
    required this.createdAt,
  });

  final String eventId;
  final List<int>? jpeg;

  /// Outros códigos que a câmara tinha à vista, separados por ' · '.
  final String seenWith;
  final DateTime createdAt;
}

class RegisterScanResult {
  const RegisterScanResult({
    required this.event,
    required this.wasDuplicateSerial,
    this.relinked = 0,
  });

  final ScanEvent? event;
  final bool wasDuplicateSerial;

  /// Leituras anteriores do mesmo NN (código de barras) que passaram para o
  /// produto deste DataMatrix. Se > 0 a lista deve ser recarregada.
  final int relinked;
}
