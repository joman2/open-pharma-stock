// Integration draft: copy to test/ after AppLocalizations resolves
// `legacyMessageKeys[source] ?? recentMessageKeys[source]`.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/l10n/app_localizations.dart';
import 'package:open_pharma_stock/l10n/legacy_message_keys.dart';

void main() {
  const en = Locale('en');
  const pt = Locale('pt', 'PT');

  testWidgets('every drafted recent message resolves in EN and PT', (
    tester,
  ) async {
    final english = (await tester.runAsync(() => AppLocalizations.load(en)))!;
    final portuguese = (await tester.runAsync(
      () => AppLocalizations.load(pt),
    ))!;
    for (final source in recentMessageKeys.keys) {
      expect(english.text(source), isNotEmpty, reason: 'EN: $source');
      expect(portuguese.text(source), source, reason: 'PT: $source');
    }
  });

  testWidgets('recent templates format in English', (tester) async {
    final english = (await tester.runAsync(() => AppLocalizations.load(en)))!;
    expect(english.text('Guardar'), 'Save');
    expect(english.text('Começar'), 'Start');
    expect(english.format(r'$seconds segundos', {'seconds': 5}), '5 seconds');
    expect(
      english.format(r'São $count embalagens?', {'count': 3}),
      'Are there 3 packages?',
    );
    expect(
      english.format(r'Adicionar outra foto ($current/3)', {'current': 2}),
      'Add another photo (2/3)',
    );
  });
}
