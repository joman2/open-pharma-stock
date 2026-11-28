// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/export/file_profile.dart';
import 'package:open_pharma_stock/export/inventory_exporter.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';

import 'support/test_medication_catalog.dart';

void main() {
  const sifarma = FileProfile.sifarma;

  test('Sifarma: code 13, comma, quantity 3 per line, CRLF', () {
    final out = InventoryExporter.formatFixedWidth([
      (code: '05601234567890', quantity: 2), // EAN-13 stored as GTIN-14
      (code: '1234567', quantity: 12), // CNP
    ], sifarma);
    expect(out, '0000001234567,012\r\n5601234567890,002\r\n');
  });

  test('profile digits, order and separator are applied', () {
    const profile = FileProfile(
      id: 'x',
      name: 'Qtd 4 + código 8',
      codeFirst: false,
      codeDigits: 8,
      quantityDigits: 4,
      separator: '',
    );
    final out = InventoryExporter.formatFixedWidth([
      (code: '1234567', quantity: 5),
    ], profile);
    expect(out, '000501234567\r\n');
  });

  test('sums duplicates and splits quantities above the field maximum', () {
    final out = InventoryExporter.formatFixedWidth([
      (code: '5601234567890', quantity: 600),
      (code: '05601234567890', quantity: 500),
    ], sifarma);
    expect(out, '5601234567890,999\r\n5601234567890,101\r\n');
  });

  test('skips codes the target program cannot read', () {
    expect(InventoryExporter.fixedWidthCode('ABC123'), isNull);
    expect(InventoryExporter.fixedWidthCode('15601234567897'), isNull);
    expect(InventoryExporter.fixedWidthCode('96385074'), '0000096385074');
  });

  test('profiles and Sifarma digits survive a save/load round trip', () {
    const custom = FileProfile(
      id: 'c',
      name: 'Outro',
      codeFirst: false,
      codeDigits: 7,
      quantityDigits: 4,
      separator: ';',
      extension: 'csv',
    );
    final raw = FileProfile.encodeList([custom]);
    expect(FileProfile.decodeList(raw), [custom]);
    expect(FileProfile.decodeList('lixo'), FileProfile.defaultProfiles);
    final digits = sifarma.copyWith(codeDigits: 14, quantityDigits: 4);
    expect(FileProfile.decode(FileProfile.encode(digits), sifarma), digits);
  });

  test('custom template produces one entry per product', () async {
    final repository = InMemoryInventoryRepository();
    final session = await repository.createSession('Prateleira');
    await repository.registerScan(sessionId: session.id, raw: '5601234567890');
    await repository.registerScan(sessionId: session.id, raw: '5609876543210');
    final exporter = InventoryExporter(
      repository: repository,
      enrichmentService: createTestEnrichmentService(),
    );
    final out = await exporter.buildCustomPreview(
      session.id,
      '{{codigo}};{{quantidade}}',
    );
    expect(out.split('\n'), hasLength(2));
  });
}
