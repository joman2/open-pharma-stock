// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/export/file_profile.dart';
import 'package:open_pharma_stock/export/inventory_exporter.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/presentation/inventory_page.dart';

import 'support/test_medication_catalog.dart';

void main() {
  const sifarma = FileProfile.sifarma;
  final sifarma13 = sifarma.copyWith(codeDigits: 13);

  test('Sifarma default: CNP 7 + quantity 3, no separator, CRLF', () {
    expect(sifarma.codeDigits, 7);
    expect(sifarma.quantityDigits, 3);
    final out = InventoryExporter.formatFixedWidth([
      (code: '05601234567890', quantity: 2), // só EAN: não cabe em 7
      (code: '1234567', quantity: 12), // CNP
    ], sifarma);
    expect(out, '1234567012\r\n');
  });

  test('Sifarma with 13 digits pads the CNP and keeps EAN-13', () {
    final out = InventoryExporter.formatFixedWidth([
      (code: '05601234567890', quantity: 2), // EAN-13 stored as GTIN-14
      (code: '1234567', quantity: 12), // CNP
    ], sifarma13);
    expect(out, '0000001234567012\r\n5601234567890002\r\n');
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
    ], sifarma13);
    expect(out, '5601234567890999\r\n5601234567890101\r\n');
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

  test(
    'Sifarma exports the CNP (NN, AI 714) read from the DataMatrix',
    () async {
      final repository = InMemoryInventoryRepository();
      final session = await repository.createSession('Ritalina');
      const gs = '\u001d';
      const dataMatrix =
          '010426002052125121999JG0C0AG1VNOWW${gs}10401908${gs}17280630'
          '7143761988';
      await repository.registerScan(sessionId: session.id, raw: dataMatrix);
      await repository.registerScan(
        sessionId: session.id,
        raw: dataMatrix.replaceFirst('VNOWW', 'VNOXX'),
      );
      await repository.registerScan(
        sessionId: session.id,
        raw: '5601234567890',
      );
      final exporter = InventoryExporter(
        repository: repository,
        enrichmentService: createTestEnrichmentService(),
      );
      final out = await exporter.exportFixedWidth(session.id, sifarma);
      expect(out, '3761988002\r\n');
      expect(await exporter.fixedWidthSkipped(session.id, sifarma), [
        '05601234567890',
      ]);
      expect(
        await exporter.exportFixedWidth(session.id, sifarma13),
        '0000003761988002\r\n5601234567890001\r\n',
      );
      // No ficheiro do Sifarma só entram CNP, mesmo com 13 dígitos.
      expect(
        await exporter.exportFixedWidth(session.id, sifarma13, onlyCnp: true),
        '0000003761988002\r\n',
      );
      expect(
        await exporter.fixedWidthSkipped(session.id, sifarma13, onlyCnp: true),
        ['05601234567890'],
      );
      expect(InventoryExporter.cnpFromRaw(dataMatrix), '3761988');
      expect(InventoryExporter.cnpFromRaw('5601234567890'), isNull);
    },
  );

  test('template variables separate CNP, GTIN and the pharmacy code', () {
    final exporter = InventoryExporter(
      repository: InMemoryInventoryRepository(),
      enrichmentService: createTestEnrichmentService(),
    );
    InventoryExportRow row(String code, String? cnp) => InventoryExportRow(
      code: code,
      cnp: cnp,
      name: 'X',
      quantity: 1,
      expiry: null,
      lot: null,
      activeSubstance: null,
      strength: null,
      pharmaceuticalForm: null,
      presentation: null,
      holder: null,
      leafletUrl: null,
      rcmUrl: null,
      sourceLabel: 'CSV',
    );
    final withCnp = exporter.buildTemplateVariables(
      sessionName: 's',
      now: DateTime(2026),
      item: row('04260020521251', '3761988'),
    );
    expect(withCnp['cnp'], '3761988');
    expect(withCnp['gtin'], '4260020521251');
    expect(withCnp['codigo'], '3761988');
    final eanOnly = exporter.buildTemplateVariables(
      sessionName: 's',
      now: DateTime(2026),
      item: row('05601234567890', null),
    );
    expect(eanOnly['cnp'], '');
    expect(eanOnly['codigo'], '5601234567890');
  });

  test('export file is named after the inventory', () {
    expect(exportFileBaseName('Prateleira A'), 'Prateleira A');
    expect(exportFileBaseName('Frigorífico 2/3: topo?'), 'Frigorífico 23 topo');
    expect(exportFileBaseName(r'a\b'), 'ab');
    expect(exportFileBaseName('  ...  '), 'inventario');
  });
}
