import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/inventory/data/app_database.dart';
import 'package:open_pharma_stock/features/inventory/data/drift_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/domain/inventory_repository.dart';

void main() {
  final repositories = <String, InventoryRepository Function()>{
    'memória': InMemoryInventoryRepository.new,
    'drift': () => DriftInventoryRepository(
      db: AppDatabase.forTesting(NativeDatabase.memory()),
    ),
  };
  for (final entry in repositories.entries) {
    test(
      'guarda a foto e os códigos à vista de uma leitura (${entry.key})',
      () async {
        final repository = entry.value();
        final session = await repository.createSession('A');
        final event = (await repository.registerScan(
          sessionId: session.id,
          raw: '7613035318809',
        )).event!;
        expect(await repository.getSnapshot(event.id), isNull);
        await repository.saveSnapshot(
          eventId: event.id,
          sessionId: session.id,
          jpeg: [0xff, 0xd8, 0xff],
          seenWith: 'DataMatrix NN 3761988',
        );
        final snapshot = await repository.getSnapshot(event.id);
        expect(snapshot?.jpeg, [0xff, 0xd8, 0xff]);
        expect(snapshot?.seenWith, 'DataMatrix NN 3761988');

        expect(await repository.snapshotUsage(), (count: 1, bytes: 3));
        expect(await repository.deleteAllSnapshots(), 1);
        expect(await repository.getSnapshot(event.id), isNull);
        expect(await repository.snapshotUsage(), (count: 0, bytes: 0));
        // A leitura continua contada.
        expect((await repository.listItems(session.id)).single.qty, 1);

        await repository.saveSnapshot(eventId: event.id, sessionId: session.id);
        await repository.deleteSession(session.id);
        expect(await repository.getSnapshot(event.id), isNull);
      },
    );
  }
}
