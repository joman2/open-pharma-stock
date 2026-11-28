import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'inventory_export_file_store.dart';

class WebInventoryExportFileStore implements InventoryExportFileStore {
  @override
  Future<void> save(String name, String content, String mimeType) =>
      XFile.fromData(
        utf8.encode(content),
        name: name,
        mimeType: mimeType,
      ).saveTo(name);
}

InventoryExportFileStore createExportFileStore() =>
    WebInventoryExportFileStore();
