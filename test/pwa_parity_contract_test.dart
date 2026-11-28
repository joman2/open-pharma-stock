import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/inventory/data/app_database.dart';
import 'package:open_pharma_stock/features/inventory/data/drift_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/domain/inventory_repository.dart';

void main() {
  final cases =
      (jsonDecode(File('test/data/pwa_parity_cases.json').readAsStringSync())
              as List<Object?>)
          .cast<Map<String, Object?>>();

  for (final fixture in cases) {
    test('PWA parity fixture: ${fixture['id']}', () async {
      final memory = await _runFixture(InMemoryInventoryRepository(), fixture);
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        final drift = await _runFixture(
          DriftInventoryRepository(db: database),
          fixture,
        );
        expect(drift, memory, reason: 'Drift must preserve the domain result');
        expect(memory, fixture['expected']);
      } finally {
        await database.close();
      }
    });
  }
}

Future<Map<String, Object?>> _runFixture(
  InventoryRepository repository,
  Map<String, Object?> fixture,
) async {
  final session = await repository.createSession(
    'PWA synthetic ${fixture['id']}',
    barcodeQuantityPromptEnabled: fixture['sessionQuantityPrompt']! as bool,
  );
  final duplicateResults = <bool>[];
  var sessionExists = true;

  for (final command
      in (fixture['commands']! as List<Object?>).cast<Map<String, Object?>>()) {
    switch (command['op']) {
      case 'scan':
        final result = await repository.registerScan(
          sessionId: session.id,
          raw: command['raw']! as String,
        );
        duplicateResults.add(result.wasDuplicateSerial);
      case 'deleteFirstEvent':
        final events = await repository.listEventsForSession(session.id);
        expect(events, isNotEmpty, reason: 'fixture deletes an existing event');
        expect(await repository.deleteEvent(events.first.id), isTrue);
      case 'setQuantityPrompt':
        await repository.updateSessionBarcodeQuantityPrompt(
          session.id,
          command['enabled']! as bool,
        );
      case 'deleteSession':
        await repository.deleteSession(session.id);
        sessionExists = await repository.getSession(session.id) != null;
      default:
        fail('Unknown fixture command: ${command['op']}');
    }
  }

  final currentSession = await repository.getSession(session.id);
  final items = await repository.listItems(session.id);
  final events = await repository.listEventsForSession(session.id);
  final expected = fixture['expected']! as Map<String, Object?>;
  return <String, Object?>{
    if (expected.containsKey('duplicateResults'))
      'duplicateResults': duplicateResults,
    if (expected.containsKey('sessionExists')) 'sessionExists': sessionExists,
    if (expected.containsKey('sessionQuantityPrompt'))
      'sessionQuantityPrompt': currentSession?.barcodeQuantityPromptEnabled,
    'items': items
        .map(
          (item) => <String, Object?>{
            'productCode': item.productCode,
            'codeType': item.codeType,
            'qty': item.qty,
          },
        )
        .toList(),
    'events': events
        .map(
          (event) => <String, Object?>{
            'productCode': event.productCode,
            'codeType': event.codeType,
            'raw': event.raw,
            'serialNumber': event.serialNumber,
            'lot': event.lot,
            'expiry': event.expiry?.toIso8601String().substring(0, 10),
            'isDeleted': event.isDeleted,
          },
        )
        .toList(),
  };
}
