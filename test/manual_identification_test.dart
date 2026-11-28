import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/app/theme/app_theme.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/domain/models.dart';
import 'package:open_pharma_stock/features/inventory/presentation/product_detail_page.dart';
import 'package:open_pharma_stock/features/medication_catalog/application/lookup_hints.dart';
import 'package:open_pharma_stock/features/medication_catalog/domain/models.dart';
import 'package:open_pharma_stock/features/medication_catalog/photo/box_ocr_service.dart';

import 'support/test_medication_catalog.dart';

void main() {
  testWidgets('manual entry starts empty and rejects an empty name', (
    tester,
  ) async {
    final fixture = await _fixture();
    await _pump(tester, fixture);

    await tester.tap(find.text('Preencher dados'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmar texto da caixa'), findsOneWidget);
    expect(
      (tester.widgetList<TextField>(find.byType(TextField)).first)
          .controller!
          .text,
      isEmpty,
    );

    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(find.text('O nome é obrigatório.'), findsOneWidget);
    expect(await fixture.catalog.findPreferredMatch(fixture.hints), isNull);
  });

  testWidgets('manual name saves and resolves locally', (tester) async {
    final fixture = await _fixture();
    await _pump(tester, fixture);

    await tester.tap(find.text('Preencher dados'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Nome manual');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(find.text('Nome manual'), findsWidgets);
    final match = await fixture.catalog.findPreferredMatch(fixture.hints);
    expect(match?.entry.displayName, 'Nome manual');
    expect(match?.entry.sourceName, MedicationSource.photoConfirmed);
  });

  testWidgets('additional OCR fills only empty fields', (tester) async {
    final fixture = await _fixture();
    final ocr = _FakeBoxOcrService(
      response: jsonEncode({'text': 'OCR nome\n500 mg\nComprimido'}),
    );
    await _pump(tester, fixture, ocr: ocr);

    await tester.tap(find.text('Preencher dados'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Nome manual');
    await tester.enterText(fields.at(1), '');
    await tester.ensureVisible(find.textContaining('Adicionar outra foto'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Adicionar outra foto'));
    await tester.pumpAndSettle();

    expect(
      (tester.widgetList<TextField>(fields).elementAt(0)).controller!.text,
      'Nome manual',
    );
    expect(
      (tester.widgetList<TextField>(fields).elementAt(1)).controller!.text,
      '500 mg',
    );
    expect(ocr.pickCalls, 1);
  });
}

class _Fixture {
  _Fixture(this.repository, this.session, this.item, this.catalog, this.hints);
  final InMemoryInventoryRepository repository;
  final InventorySession session;
  final InventoryItem item;
  final TestMedicationCatalogRepository catalog;
  final List<LookupHint> hints;
}

Future<_Fixture> _fixture() async {
  final repository = InMemoryInventoryRepository();
  final session = await repository.createSession('OCR');
  await repository.registerScan(
    sessionId: session.id,
    raw: '010560123456789017250101',
  );
  final item = (await repository.listItems(session.id)).single;
  final catalog = TestMedicationCatalogRepository();
  return _Fixture(
    repository,
    session,
    item,
    catalog,
    LookupHints.fromInventoryItem(item),
  );
}

Future<void> _pump(
  WidgetTester tester,
  _Fixture fixture, {
  BoxOcrService? ocr,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.dark),
      home: ProductDetailPage(
        repository: fixture.repository,
        enrichmentService: createTestEnrichmentService(
          repository: fixture.catalog,
        ),
        session: fixture.session,
        item: fixture.item,
        boxOcrService: ocr,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _FakeBoxOcrService implements BoxOcrService {
  _FakeBoxOcrService({required this.response});
  final String response;
  int pickCalls = 0;
  @override
  Future<String> pickAndRecognize({
    void Function(String status)? onProgress,
  }) async {
    pickCalls++;
    onProgress?.call('A reconhecer texto…');
    return response;
  }

  @override
  Future<void> cancel() async {}
}
