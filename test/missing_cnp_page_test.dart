import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/export/cnp_links.dart';
import 'package:open_pharma_stock/features/inventory/domain/models.dart';
import 'package:open_pharma_stock/features/inventory/presentation/missing_cnp_page.dart';
import 'package:open_pharma_stock/features/inventory/presentation/read_code_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const gs = '\u001d';
  const dataMatrix = '0103662042009693${gs}104071H${gs}17280930';

  ScanEvent event(String code, String raw, DateTime at, {String? lot}) =>
      ScanEvent(
        id: raw + at.toIso8601String(),
        sessionId: 's',
        productCode: code,
        codeType: 'GTIN',
        raw: raw,
        serialNumber: null,
        lot: lot,
        expiry: null,
        createdAt: at,
        isDeleted: false,
      );

  test('DataMatrix reads are told apart from EAN reads', () {
    expect(isGs1DataMatrixRaw(dataMatrix), isTrue);
    expect(isGs1DataMatrixRaw('3662042014604'), isFalse);
    expect(isGs1DataMatrixRaw('03662042014604'), isFalse);
    // GS1: começa pelo FNC1 (232).
    expect(gs1DataMatrixBytes(dataMatrix).first, 232);
  });

  test('missing products keep the latest read, lot and count', () {
    final products = MissingCnpProduct.fromEvents(
      productCodes: ['03662042009693', '03662042014604'],
      events: [
        event(
          '03662042009693',
          dataMatrix,
          DateTime(2026, 11, 30, 17),
          lot: '4071H',
        ),
        event('03662042014604', '3662042014604', DateTime(2026, 11, 30, 18)),
      ],
      quantities: {'03662042009693': 2, '03662042014604': 1},
      nameOf: (_) => null,
    );
    expect(products.first.isDataMatrix, isTrue);
    expect(products.first.lot, '4071H');
    expect(products.first.quantity, 2);
    expect(products.first.barcode, '3662042009693');
    expect(products.last.isDataMatrix, isFalse);
    expect(products.last.barcode, '3662042014604');
  });

  testWidgets('writing a CNP saves it and moves on; skipped ones come back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final links = CnpLinks(await SharedPreferences.getInstance());
    final products = MissingCnpProduct.fromEvents(
      productCodes: ['03662042009693', '03662042014604'],
      events: [
        event('03662042009693', dataMatrix, DateTime(2026, 11, 30, 17)),
        event('03662042014604', '3662042014604', DateTime(2026, 11, 30, 18)),
      ],
      quantities: const {},
      nameOf: (_) => null,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MissingCnpPage(products: products, links: links),
      ),
    );
    expect(find.text('Faltam 2 CNP'), findsOneWidget);
    expect(find.byKey(const Key('read-code-datamatrix')), findsOneWidget);
    // Com DataMatrix também se pode ver o código de barras.
    await tester.tap(find.text('Código de barras'));
    await tester.pump();
    expect(find.byKey(const Key('read-code-barcode')), findsOneWidget);

    await tester.tap(find.textContaining('Saltar'));
    await tester.pumpAndSettle();
    // Só código de barras: abre logo nele, sem escolha.
    expect(find.byKey(const Key('read-code-barcode')), findsOneWidget);
    expect(find.byKey(const Key('read-code-kind')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('missing-cnp-field')),
      '5440987',
    );
    await tester.pump();
    await tester.tap(find.text('Guardar e seguinte'));
    await tester.pumpAndSettle();
    expect(links.cnpFor('03662042014604'), '5440987');

    // O saltado volta, agora como "procure pela caixa".
    expect(find.text('Falta 1 CNP'), findsOneWidget);
    expect(find.textContaining('não conheceu'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('missing-cnp-field')),
      '7654321',
    );
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(find.text('Já não falta nenhum CNP'), findsOneWidget);
  });
}
