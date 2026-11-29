import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/inventory/data/app_database.dart';
import 'package:open_pharma_stock/features/inventory/data/drift_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:open_pharma_stock/features/inventory/domain/inventory_repository.dart';

// DataMatrix com GTIN, NN 3761988 (AI 714) e série; e o código de barras do NN.
const dataMatrix1 = '0105601234567890215SERIE1\u001D7143761988';
const dataMatrix2 = '0105601234567890215SERIE2\u001D7143761988';
const nnBarcode = '3761988';

void main() {
  final repositories = <String, InventoryRepository Function()>{
    'memória': InMemoryInventoryRepository.new,
    'drift': () => DriftInventoryRepository(
      db: AppDatabase.forTesting(NativeDatabase.memory()),
    ),
  };

  for (final entry in repositories.entries) {
    group('NN e DataMatrix contam no mesmo produto (${entry.key})', () {
      test('DataMatrix primeiro, depois o código de barras do NN', () async {
        final repository = entry.value();
        final session = await repository.createSession('A');
        await repository.registerScan(sessionId: session.id, raw: dataMatrix1);
        final resolved = await repository.resolveProduct(
          sessionId: session.id,
          raw: nnBarcode,
          formatHint: 'CODE_128',
        );
        expect(resolved.productCode, '05601234567890');
        await repository.registerScan(
          sessionId: session.id,
          raw: nnBarcode,
          formatHint: 'CODE_128',
        );
        final items = await repository.listItems(session.id);
        expect(items, hasLength(1));
        expect(items.single.qty, 2);
      });

      test('código de barras do NN primeiro, depois o DataMatrix', () async {
        final repository = entry.value();
        final session = await repository.createSession('B');
        await repository.registerScan(sessionId: session.id, raw: nnBarcode);
        await repository.registerScan(sessionId: session.id, raw: nnBarcode);
        final outcome = await repository.registerScan(
          sessionId: session.id,
          raw: dataMatrix1,
        );
        expect(outcome.relinked, 2);
        await repository.registerScan(sessionId: session.id, raw: dataMatrix2);
        final items = await repository.listItems(session.id);
        expect(items, hasLength(1));
        expect(items.single.productCode, '05601234567890');
        expect(items.single.qty, 4);
      });

      test('NN conhecido de outro inventário também junta', () async {
        final repository = entry.value();
        final first = await repository.createSession('C');
        await repository.registerScan(sessionId: first.id, raw: dataMatrix1);
        final second = await repository.createSession('D');
        await repository.registerScan(sessionId: second.id, raw: nnBarcode);
        await repository.registerScan(sessionId: second.id, raw: dataMatrix2);
        final items = await repository.listItems(second.id);
        expect(items, hasLength(1));
        expect(items.single.qty, 2);
      });

      test('outro NN não se mistura', () async {
        final repository = entry.value();
        final session = await repository.createSession('E');
        await repository.registerScan(sessionId: session.id, raw: dataMatrix1);
        await repository.registerScan(sessionId: session.id, raw: '1234567');
        final items = await repository.listItems(session.id);
        expect(items, hasLength(2));
      });
    });
  }
}
