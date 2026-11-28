import 'inventory_export_file_store_native.dart'
    if (dart.library.html) 'inventory_export_file_store_web.dart';

abstract class InventoryExportFileStore {
  Future<void> save(String name, String content, String mimeType);
}

InventoryExportFileStore createInventoryExportFileStore() =>
    createExportFileStore();
