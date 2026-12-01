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

  testWidgets(
    'one by one: Enter saves and moves on, back corrects, end exports',
    (tester) async {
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
      MissingCnpExit? exit;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                exit = await showMissingCnpPage(
                  context,
                  products: products,
                  links: links,
                  canExport: true,
                );
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Faltam 2 CNP'), findsOneWidget);
      expect(find.text('1 de 2'), findsOneWidget);
      // DataMatrix por omissão, com o código de barras à escolha.
      expect(find.byKey(const Key('read-code-datamatrix')), findsOneWidget);
      await tester.tap(find.text('Código de barras'));
      await tester.pump();
      expect(find.byKey(const Key('read-code-barcode')), findsOneWidget);

      // Enter com 7 dígitos guarda e passa ao seguinte.
      await tester.enterText(
        find.byKey(const Key('missing-cnp-field')),
        '1111111',
      );
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(links.cnpFor('03662042009693'), '1111111');
      expect(find.text('2 de 2'), findsOneWidget);
      // Só código de barras: sem escolha.
      expect(find.byKey(const Key('read-code-kind')), findsNothing);

      // Anterior: mostra o que se escreveu e deixa corrigir.
      await tester.tap(find.text('Anterior'));
      await tester.pumpAndSettle();
      expect(find.textContaining('já tem CNP'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('missing-cnp-field')),
        '2222222',
      );
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(links.cnpFor('03662042009693'), '2222222');

      // Saltar o último: no fim, exportar sem ele.
      await tester.tap(find.text('Saltar'));
      await tester.pumpAndSettle();
      expect(find.text('Falta 1 CNP'), findsWidgets);
      await tester.tap(find.byKey(const Key('missing-cnp-export')));
      await tester.pumpAndSettle();
      expect(exit, MissingCnpExit.export);
    },
  );

  testWidgets('all view lists every missing product with its field', (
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
    await tester.tap(find.text('Todos'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('missing-cnp-field-03662042009693')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('missing-cnp-field-03662042009693')),
      '3333333',
    );
    await tester.pump();
    await tester.tap(find.text('Guardar').first);
    await tester.pumpAndSettle();
    expect(links.cnpFor('03662042009693'), '3333333');
    expect(find.text('Falta 1 CNP'), findsOneWidget);
  });

  testWidgets('with the keyboard open the code stays above the field', (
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
    await tester.pumpAndSettle();
    // Teclado numérico aberto (~330 px).
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('missing-cnp-field'));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    expect(find.text('Guardar e seguinte'), findsNothing);
    final code = tester.getRect(find.byKey(const Key('read-code-datamatrix')));
    final input = tester.getRect(field);
    expect(code.bottom, lessThanOrEqualTo(input.top));
    expect(code.top, greaterThanOrEqualTo(0));
    expect(input.bottom, lessThanOrEqualTo(812 - 330));
    // Enter guarda e passa ao seguinte sem fechar o teclado.
    await tester.enterText(field, '1234567');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(links.cnpFor('03662042009693'), '1234567');
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    expect(find.byKey(const Key('read-code-barcode')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
