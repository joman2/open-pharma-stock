import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/inventory/presentation/cnp_sheet.dart';

void main() {
  testWidgets('with a photo the keyboard waits; buttons stay above it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => askCnp(
              context,
              name: 'EAN 3662042014604',
              productCode: '03662042014604',
              counting: true,
              photo: Future.value(null),
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('cnp-field'));
    expect(tester.widget<TextField>(field).autofocus, isFalse);

    // Teclado aberto: "Não contar" e "Guardar CNP" acima dele.
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
    final skip = tester.getRect(find.text('Não contar'));
    expect(skip.bottom, lessThanOrEqualTo(812 - 330));
    expect(find.text('Guardar CNP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
