import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:open_pharma_stock/scanner/mobile_scanner_engine.dart';
import 'package:open_pharma_stock/scanner/scanner_engine.dart';

void main() {
  test('barcodes use per-value deterministic cooldown', () async {
    var now = DateTime(2026, 1, 1);
    final engine = MobileScannerEngine(
      mode: ScanMode.barcodes,
      clock: () => now,
    );
    final values = <String>[];
    final subscription = engine.scans.listen((scan) => values.add(scan.raw));
    BarcodeCapture capture(String value) => BarcodeCapture(
      barcodes: [Barcode(rawValue: value, format: BarcodeFormat.ean13)],
    );

    engine.handleDetect(capture('A'));
    now = now.add(const Duration(milliseconds: 4999));
    engine.handleDetect(capture('A'));
    engine.handleDetect(capture('B'));
    engine.handleDetect(capture('A'));
    now = now.add(const Duration(milliseconds: 1));
    engine.handleDetect(capture('A'));

    await Future<void>.delayed(Duration.zero);
    expect(values, ['A', 'B', 'A']);
    await subscription.cancel();
    await engine.dispose();
  });

  test('custom interval is honored', () async {
    var now = DateTime(2026, 1, 1);
    final engine = MobileScannerEngine(
      mode: ScanMode.barcodes,
      barcodeRepeatInterval: const Duration(seconds: 10),
      clock: () => now,
    );
    final values = <String>[];
    final subscription = engine.scans.listen((scan) => values.add(scan.raw));
    final capture = BarcodeCapture(
      barcodes: [Barcode(rawValue: 'A', format: BarcodeFormat.ean13)],
    );
    engine.handleDetect(capture);
    now = now.add(const Duration(seconds: 9, milliseconds: 999));
    engine.handleDetect(capture);
    now = now.add(const Duration(milliseconds: 1));
    engine.handleDetect(capture);
    await Future<void>.delayed(Duration.zero);
    expect(values, ['A', 'A']);
    await subscription.cancel();
    await engine.dispose();
  });

  test('automatic engine emits Data Matrix and EAN formats together', () async {
    final engine = MobileScannerEngine(mode: ScanMode.dataMatrix);
    final values = <ScanResult>[];
    final subscription = engine.scans.listen(values.add);
    engine.handleDetect(
      BarcodeCapture(
        barcodes: [
          Barcode(
            rawValue: '0101234567890128\u001d21SERIAL001',
            format: BarcodeFormat.dataMatrix,
          ),
          Barcode(rawValue: '7891234567890', format: BarcodeFormat.ean13),
        ],
      ),
    );

    await Future<void>.delayed(Duration.zero);
    expect(values.map((scan) => scan.format), ['DATA_MATRIX', 'EAN_13']);
    await subscription.cancel();
    await engine.dispose();
  });
}
