// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/export/cnp_links.dart';
import 'package:open_pharma_stock/export/file_profile.dart';
import 'package:open_pharma_stock/export/inventory_exporter.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/presentation/cnp_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_medication_catalog.dart';

Future<CnpLinks> _links() async {
  SharedPreferences.setMockInitialValues({});
  return CnpLinks(await SharedPreferences.getInstance());
}

void main() {
  test('guarda e devolve o CNP de um EAN; ignora valores inválidos', () async {
    final links = await _links();
    await links.link('07613035318809', '7479535');
    await links.link('07613035318809', '12345'); // inválido
    await links.link('1234567', '1234567'); // o próprio CNP
    expect(links.cnpFor('07613035318809'), '7479535');
    expect(links.all, hasLength(1));
  });

  test('lê o CNP do texto da foto da caixa', () {
    expect(
      CnpLinks.fromPhotoText('44459519 - TD517534 - ACC012 - CNP 7479535'),
      '7479535',
    );
    expect(CnpLinks.fromPhotoText('N.º Reg. 5440987'), '5440987');
    expect(CnpLinks.fromPhotoText('Lote 1234567 7613035318809'), isNull);
  });

  test('o Sifarma recebe o CNP guardado para o EAN', () async {
    final links = await _links();
    final repository = InMemoryInventoryRepository();
    final session = await repository.createSession('Arginina');
    await repository.registerScan(sessionId: session.id, raw: '7613035318809');
    await repository.registerScan(sessionId: session.id, raw: '7613035318809');
    final exporter = InventoryExporter(
      repository: repository,
      enrichmentService: createTestEnrichmentService(),
      cnpLinks: links,
    );
    expect(await exporter.fixedWidthSkipped(session.id, FileProfile.sifarma), [
      '07613035318809',
    ]);
    await links.link('07613035318809', '7479535');
    expect(
      await exporter.fixedWidthSkipped(session.id, FileProfile.sifarma),
      isEmpty,
    );
    expect(
      await exporter.exportFixedWidth(session.id, FileProfile.sifarma),
      '7479535002\r\n',
    );
  });

  testWidgets('a gaveta avisa que não é o CNP e só guarda 7 dígitos', (
    tester,
  ) async {
    String? result = 'por abrir';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await askCnp(
                  context,
                  name: 'L-Arginina',
                  productCode: '07613035318809',
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Este código não é o CNP'), findsOneWidget);
    expect(find.textContaining('7613035318809'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cnp-field')), '74795');
    await tester.pump();
    await tester.tap(find.text('Guardar CNP'));
    await tester.pumpAndSettle();
    expect(find.text('Este código não é o CNP'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cnp-field')), '7479535');
    await tester.pump();
    await tester.tap(find.text('Guardar CNP'));
    await tester.pumpAndSettle();
    expect(result, '7479535');
  });
}
