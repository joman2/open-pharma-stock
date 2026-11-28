import 'app_backup_file_store_native.dart'
    if (dart.library.html) 'app_backup_file_store_web.dart';

abstract class AppBackupFileStore {
  bool get isAndroid;
  Future<void> writeText(String path, String content);
  Future<String> readText(String path);
  Future<String> defaultPath(String fileName);
  Future<List<AppBackupFileCandidate>> findCandidates();
  Future<void> saveDownload(String name, String content);
}

class AppBackupFileCandidate {
  const AppBackupFileCandidate(this.path, this.label, this.modifiedAt);
  final String path;
  final String label;
  final DateTime modifiedAt;
}

AppBackupFileStore createAppBackupFileStore() => createFileStore();
