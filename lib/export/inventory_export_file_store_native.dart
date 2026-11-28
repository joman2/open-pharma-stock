import 'dart:io';
import 'inventory_export_file_store.dart';

class NativeInventoryExportFileStore implements InventoryExportFileStore {
  @override
  Future<void> save(String name, String content, String mimeType) =>
      File(name).writeAsString(content);
}

InventoryExportFileStore createExportFileStore() =>
    NativeInventoryExportFileStore();
