import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

QueryExecutor openPlatformDatabaseConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(
      '${dbFolder.path}${Platform.pathSeparator}open_pharma_stock.sqlite',
    );
    return NativeDatabase(file);
  });
}
