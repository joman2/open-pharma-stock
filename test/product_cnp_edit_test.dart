import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/app/theme/app_theme.dart';
import 'package:open_pharma_stock/export/cnp_links.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/presentation/product_detail_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_medication_catalog.dart';

void main() {
  testWidgets('a hand-written CNP can be deleted from the product page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final links = CnpLinks(await SharedPreferences.getInstance());
    final repository = InMemoryInventoryRepository();
    final session = await repository.createSession('Gaveta');
    await repository.registerScan(sessionId: session.id, raw: '3662042014604');
    final item = (await repository.listItems(session.id)).single;
    await links.link(item.productCode, '6157362');

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: ProductDetailPage(
          repository: repository,
          enrichmentService: createTestEnrichmentService(),
          session: session,
          item: item,
          cnpLinks: links,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('6157362'), findsOneWidget);

    await tester.tap(find.byKey(const Key('product-cnp-chip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('product-cnp-delete')));
    await tester.pumpAndSettle();

    expect(links.cnpFor(item.productCode), isNull);
    expect(find.text('Falta o CNP · Escrever'), findsOneWidget);
  });

  testWidgets('a CNP read from the Portuguese DataMatrix cannot be edited', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final links = CnpLinks(await SharedPreferences.getInstance());
    final repository = InMemoryInventoryRepository();
    final session = await repository.createSession('Gaveta');
    const gs = '\u001d';
    await repository.registerScan(
      sessionId: session.id,
      raw: '010426002052125121999JG0C0AG1VNOWW${gs}7143761988',
    );
    final item = (await repository.listItems(session.id)).single;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: ProductDetailPage(
          repository: repository,
          enrichmentService: createTestEnrichmentService(),
          session: session,
          item: item,
          cnpLinks: links,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('3761988'), findsOneWidget);
    expect(find.byIcon(Icons.edit_rounded), findsNothing);
  });
}
