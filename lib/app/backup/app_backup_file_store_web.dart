import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'app_backup_file_store.dart';

class WebAppBackupFileStore implements AppBackupFileStore {
  @override
  bool get isAndroid => false;
  @override
  Future<void> writeText(String path, String content) =>
      saveDownload(path, content);
  @override
  Future<String> readText(String path) => XFile(path).readAsString();
  @override
  Future<String> defaultPath(String fileName) async => fileName;
  @override
  Future<List<AppBackupFileCandidate>> findCandidates() async => const [];
  @override
  Future<void> saveDownload(String name, String content) => XFile.fromData(
    utf8.encode(content),
    name: name,
    mimeType: 'application/json',
  ).saveTo(name);
}

AppBackupFileStore createFileStore() => WebAppBackupFileStore();
