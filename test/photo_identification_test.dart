import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/medication_catalog/application/lookup_hints.dart';
import 'package:open_pharma_stock/features/medication_catalog/domain/models.dart';

import 'support/test_medication_catalog.dart';

void main() {
  const hints = [
    LookupHint(
      normalizedCode: '56000000000001',
      codeKind: MedicationCodeKind.gtin,
      label: 'GTIN',
    ),
  ];

  test('foto confirmada persiste e volta a resolver o mesmo código', () async {
    final repository = TestMedicationCatalogRepository();
    final service = createTestEnrichmentService(repository: repository);
    await service.saveConfirmedPhotoIdentification(
      hints: hints,
      displayName: 'Paracetamol',
      strength: '500 mg',
    );

    final resolved = await service.resolveNow(hints);
    expect(resolved.medication?.entry.displayName, 'Paracetamol');
    expect(resolved.preferredSourceName, MedicationSource.photoConfirmed);
    expect(
      (await service.resolveNow(const [
        LookupHint(
          normalizedCode: '56000000000002',
          codeKind: MedicationCodeKind.gtin,
          label: 'GTIN',
        ),
      ])).medication,
      isNull,
    );
  });

  test(
    'CSV 1000 mantém preferência sobre foto 900 e nome vazio não muta',
    () async {
      final repository = TestMedicationCatalogRepository();
      final service = createTestEnrichmentService(repository: repository);
      await service.saveConfirmedPhotoIdentification(
        hints: hints,
        displayName: 'Foto',
      );
      await repository.replaceCsvCatalog(
        medications: const [
          CatalogImportMedicationInput(
            sourceName: MedicationSource.csvManual,
            sourcePriority: MedicationSourcePriority.csvManual,
            sourceRecordId: 'csv',
            canonicalCode: '56000000000001',
            displayName: 'CSV',
            activeSubstance: null,
            strength: null,
            pharmaceuticalForm: null,
            presentation: null,
            holder: null,
            leafletUrl: null,
            rcmUrl: null,
            sourceUrl: null,
            imageUrl: null,
            lookupCodes: [
              CatalogImportLookupInput(
                normalizedCode: '56000000000001',
                codeKind: MedicationCodeKind.gtin,
                isPrimary: true,
              ),
            ],
          ),
        ],
        sourceLabel: 'catalog.csv',
        invalidRowCount: 0,
        warnings: const [],
      );

      expect(
        (await service.resolveNow(hints)).medication?.entry.displayName,
        'CSV',
      );
      await service.saveConfirmedPhotoIdentification(
        hints: hints,
        displayName: '',
      );
      expect(
        (await service.resolveNow(hints)).medication?.entry.displayName,
        'CSV',
      );
    },
  );
}
