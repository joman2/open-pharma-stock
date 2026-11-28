import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

QueryExecutor openPlatformDatabaseConnection() {
  return DatabaseConnection.delayed(_openPersistentWebConnection());
}

Future<DatabaseConnection> _openPersistentWebConnection() async {
  final opened = await WasmDatabase.open(
    databaseName: 'open_pharma_stock',
    sqlite3Uri: Uri.parse('sqlite3.wasm'),
    driftWorkerUri: Uri.parse('drift_worker.js'),
  );
  if (opened.chosenImplementation == WasmStorageImplementation.inMemory ||
      opened.chosenImplementation ==
          WasmStorageImplementation.unsafeIndexedDb) {
    await opened.resolvedExecutor.close();
    throw StateError(
      'Persistent safe database storage is unavailable: '
      '${opened.chosenImplementation.name}',
    );
  }
  return opened.resolvedExecutor;
}
