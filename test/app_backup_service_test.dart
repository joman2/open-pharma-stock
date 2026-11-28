import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/app/backup/app_backup_service.dart';
import 'package:open_pharma_stock/app/settings/app_settings.dart';
import 'package:open_pharma_stock/features/inventory/data/app_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('backup export/import restores database rows and preferences', () async {
    SharedPreferences.setMockInitialValues({
      'tour.auto_start_enabled': false,
      'export.custom_txt_template': 'Teste {{codigo}}',
    });
    final preferences = await SharedPreferences.getInstance();
    final settings = AppSettingsController(preferences: preferences);
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final service = AppBackupService(
      database: database,
      settingsController: settings,
    );

    await database
        .into(database.inventorySessions)
        .insert(
          InventorySessionsCompanion.insert(
            id: 'session-1',
            name: 'Prateleira A',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 2),
            barcodeQuantityPromptEnabled: const Value(true),
          ),
        );
    await database
        .into(database.inventorySessions)
        .insert(
          InventorySessionsCompanion.insert(
            id: 'session-2',
            name: 'Prateleira B',
            createdAt: DateTime.utc(2026, 1, 3),
            updatedAt: DateTime.utc(2026, 1, 4),
          ),
        );
    await database
        .into(database.scanEvents)
        .insert(
          ScanEventsCompanion.insert(
            id: 'scan-1',
            sessionId: 'session-1',
            productCode: '05601234567890',
            codeType: 'GTIN',
            raw: '0105601234567890',
            createdAt: DateTime.utc(2026, 1, 2),
          ),
        );
    await database
        .into(database.medicationCatalogEntries)
        .insert(
          MedicationCatalogEntriesCompanion.insert(
            id: 'med-1',
            sourceName: 'csv_manual',
            sourcePriority: 1000,
            sourceRecordId: 'csv-1',
            canonicalCode: '05601234567890',
            displayName: 'Medicamento Teste',
            updatedAt: DateTime.utc(2026, 1, 2),
          ),
        );
    await database
        .into(database.medicationLookupCodes)
        .insert(
          MedicationLookupCodesCompanion.insert(
            id: 'lookup-1',
            medicationId: 'med-1',
            normalizedCode: '05601234567890',
            codeKind: 'GTIN',
            isPrimary: const Value(true),
          ),
        );

    final tempDir = await Directory.systemTemp.createTemp('ops-backup-test');
    final backupPath = '${tempDir.path}${Platform.pathSeparator}backup.json';

    final exportSummary = await service.exportToPath(backupPath);
    expect(exportSummary.sessionCount, 2);
    expect(exportSummary.scanCount, 1);
    expect(exportSummary.catalogEntryCount, 1);
    expect(File(backupPath).existsSync(), isTrue);

    await database.delete(database.scanEvents).go();
    await database.delete(database.medicationLookupCodes).go();
    await database.delete(database.medicationCatalogEntries).go();
    await database.delete(database.inventorySessions).go();
    await settings.setTourAutoStartEnabled(true);
    await settings.setCustomTxtTemplate('Alterado');

    final importSummary = await service.importFromPath(backupPath);

    expect(importSummary.sessionCount, 2);
    expect(importSummary.scanCount, 1);
    expect(importSummary.catalogEntryCount, 1);
    final restoredSessions = await database
        .select(database.inventorySessions)
        .get();
    expect(restoredSessions.length, 2);
    expect(
      restoredSessions
          .singleWhere((row) => row.id == 'session-1')
          .barcodeQuantityPromptEnabled,
      isTrue,
    );
    expect(
      restoredSessions
          .singleWhere((row) => row.id == 'session-2')
          .barcodeQuantityPromptEnabled,
      isFalse,
    );
    expect((await database.select(database.scanEvents).get()).length, 1);
    expect(
      (await database.select(database.medicationCatalogEntries).get()).length,
      1,
    );
    expect(settings.value.tourAutoStartEnabled, isFalse);
    expect(settings.value.customTxtTemplate, 'Teste {{codigo}}');

    await database.close();
    await tempDir.delete(recursive: true);
  });

  test('backup without quantity prompt field defaults it to false', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final service = AppBackupService(
      database: database,
      settingsController: AppSettingsController(preferences: preferences),
    );
    final tempDir = await Directory.systemTemp.createTemp(
      'ops-backup-old-test',
    );
    final backupPath = '${tempDir.path}${Platform.pathSeparator}old.json';
    await File(backupPath).writeAsString('''{
      "formatVersion": 1,
      "preferences": {},
      "inventorySessions": [{
        "id": "old-session",
        "name": "Antiga",
        "createdAt": "2026-01-01T00:00:00.000Z",
        "updatedAt": "2026-01-02T00:00:00.000Z"
      }],
      "scanEvents": [],
      "medicationCatalogEntries": [],
      "medicationLookupCodes": [],
      "medicationEnrichmentStatus": [],
      "medicationCatalogState": []
    }''');

    await service.importFromPath(backupPath);
    final session =
        (await database.select(database.inventorySessions).get()).single;
    expect(session.barcodeQuantityPromptEnabled, isFalse);

    await database.close();
    await tempDir.delete(recursive: true);
  });

  test(
    'rejects an incomplete v1 backup before replacing the destination',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      final service = AppBackupService(
        database: database,
        settingsController: AppSettingsController(preferences: preferences),
      );
      await database
          .into(database.inventorySessions)
          .insert(
            InventorySessionsCompanion.insert(
              id: 'destination-session',
              name: 'Preservar',
              createdAt: DateTime.utc(2026, 1, 1),
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
          );
      final tempDir = await Directory.systemTemp.createTemp(
        'ops-backup-invalid',
      );
      final backupPath = '${tempDir.path}${Platform.pathSeparator}invalid.json';
      await File(backupPath).writeAsString('{"formatVersion": 1}');

      await expectLater(
        service.importFromPath(backupPath),
        throwsFormatException,
      );
      expect(
        (await database.select(database.inventorySessions).get()).single.id,
        'destination-session',
      );

      await database.close();
      await tempDir.delete(recursive: true);
    },
  );

  test(
    'rejects adversarial rows before mutation and accepts a complete empty backup',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      final service = AppBackupService(
        database: database,
        settingsController: AppSettingsController(preferences: preferences),
      );
      await database
          .into(database.inventorySessions)
          .insert(
            InventorySessionsCompanion.insert(
              id: 'destination-session',
              name: 'Preservar',
              createdAt: DateTime.utc(2026, 1, 1),
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
          );
      final tempDir = await Directory.systemTemp.createTemp(
        'ops-backup-adversarial',
      );
      final backupPath = '${tempDir.path}${Platform.pathSeparator}invalid.json';
      final empty = <String, Object?>{
        'formatVersion': 1,
        'preferences': <String, Object?>{},
        'inventorySessions': <Object?>[],
        'scanEvents': <Object?>[],
        'medicationCatalogEntries': <Object?>[],
        'medicationLookupCodes': <Object?>[],
        'medicationEnrichmentStatus': <Object?>[],
        'medicationCatalogState': <Object?>[],
      };
      final session = <String, Object?>{
        'id': 'source-session',
        'name': 'Origem',
        'createdAt': '2026-01-01T00:00:00.000Z',
        'updatedAt': '2026-01-01T00:00:00.000Z',
      };
      final invalidPayloads = <Object?>[
        <String, Object?>{...empty, 'formatVersion': 2},
        <String, Object?>{
          ...empty,
          'inventorySessions': [session, session],
        },
        <String, Object?>{
          ...empty,
          'scanEvents': [
            {
              'id': 'scan-1',
              'sessionId': 'missing-session',
              'productCode': '00012345678905',
              'codeType': 'GTIN',
              'raw': '00012345678905',
              'createdAt': '2026-01-01T00:00:00.000Z',
              'isDeleted': false,
            },
          ],
        },
        <String, Object?>{
          ...empty,
          'inventorySessions': [
            {...session, 'id': 123},
          ],
        },
        <String, Object?>{
          ...empty,
          'preferences': {
            'bad.preference': {'type': 'bool', 'value': 'true'},
          },
        },
        '{"formatVersion": 1,',
      ];

      for (final payload in invalidPayloads) {
        await File(
          backupPath,
        ).writeAsString(payload is String ? payload : jsonEncode(payload));
        await expectLater(
          service.importFromPath(backupPath),
          throwsFormatException,
        );
        expect(
          (await database.select(database.inventorySessions).get()).single.id,
          'destination-session',
        );
      }

      await File(backupPath).writeAsString(jsonEncode(empty));
      final summary = await service.importFromPath(backupPath);
      expect(summary.sessionCount, 0);
      expect(
        (await database.select(database.inventorySessions).get()),
        isEmpty,
      );

      await database.close();
      await tempDir.delete(recursive: true);
    },
  );

  test(
    'rejects null sections before changing database or preferences',
    () async {
      const sections = [
        'preferences',
        'inventorySessions',
        'scanEvents',
        'medicationCatalogEntries',
        'medicationLookupCodes',
        'medicationEnrichmentStatus',
        'medicationCatalogState',
      ];
      final valid = <String, Object?>{
        'formatVersion': 1,
        'preferences': <String, Object?>{},
        'inventorySessions': <Object?>[],
        'scanEvents': <Object?>[],
        'medicationCatalogEntries': <Object?>[],
        'medicationLookupCodes': <Object?>[],
        'medicationEnrichmentStatus': <Object?>[],
        'medicationCatalogState': <Object?>[],
      };
      final invalidPayloads = <Map<String, Object?>>[
        {...valid, for (final section in sections) section: null},
        for (final section in sections) {...valid, section: null},
        {...valid, 'preferences': <Object?>[]},
        {...valid, 'inventorySessions': <String, Object?>{}},
      ];

      for (final payload in invalidPayloads) {
        SharedPreferences.setMockInitialValues({
          'keep.preference': 'preserved',
        });
        final preferences = await SharedPreferences.getInstance();
        final database = AppDatabase.forTesting(NativeDatabase.memory());
        final service = AppBackupService(
          database: database,
          settingsController: AppSettingsController(preferences: preferences),
        );
        await database
            .into(database.inventorySessions)
            .insert(
              InventorySessionsCompanion.insert(
                id: 'destination-session',
                name: 'Preservar',
                createdAt: DateTime.utc(2026, 1, 1),
                updatedAt: DateTime.utc(2026, 1, 1),
              ),
            );
        final tempDir = await Directory.systemTemp.createTemp(
          'ops-backup-null',
        );
        final backupPath = '${tempDir.path}${Platform.pathSeparator}null.json';
        await File(backupPath).writeAsString(jsonEncode(payload));

        await expectLater(
          service.importFromPath(backupPath),
          throwsFormatException,
        );
        expect(
          (await database.select(database.inventorySessions).get()).single.id,
          'destination-session',
        );
        expect(preferences.getString('keep.preference'), 'preserved');

        await database.close();
        await tempDir.delete(recursive: true);
      }
    },
  );
}
