import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/medication_catalog/photo/box_photo_fields.dart';

void main() {
  test('rejects noisy name and extracts clean combination and presentation', () {
    final fields = BoxPhotoFields.fromText(
      'E e ] & O NMeRcK\n250 mg + 36 mg + 10 mg + 3 mg\n“e ! 20 Comprimidos revestidos ;',
    );
    expect(fields.displayName, isEmpty);
    expect(fields.strength, '250 mg + 36 mg + 10 mg + 3 mg');
    expect(fields.pharmaceuticalForm.toLowerCase(), 'comprimidos revestidos');
    expect(fields.presentation, '20 Comprimidos revestidos');
  });
  test('keeps plausible product names without a fixed brand list', () {
    for (final name in [
      'Paracetamol',
      'Vitamina B12',
      'Água do Mar',
      'Produto-Saúde',
    ]) {
      final fields = BoxPhotoFields.fromText('$name\n20 comprimidos');
      expect(fields.displayName, name);
      expect(fields.presentation, '20 comprimidos');
    }
  });
  test(
    'does not replace a noisy first candidate with another guessed name',
    () {
      final fields = BoxPhotoFields.fromText('] & X @\nFebre\nCongestão nasal');
      expect(fields.displayName, isEmpty);
    },
  );
}
