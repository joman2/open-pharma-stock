import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'app_backup_file_store.dart';

class NativeAppBackupFileStore implements AppBackupFileStore {
  @override
  bool get isAndroid => Platform.isAndroid;
  @override
  Future<void> writeText(String path, String content) =>
      File(path).writeAsString(content);
  @override
  Future<String> readText(String path) => File(path).readAsString();
  @override
  Future<String> defaultPath(String fileName) async {
    Directory directory;
    if (Platform.isAndroid) {
      directory =
          await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
    } else {
      directory = await getApplicationDocumentsDirectory();
    }
    await directory.create(recursive: true);
    return '${directory.path}${Platform.pathSeparator}$fileName';
  }

  @override
  Future<List<AppBackupFileCandidate>> findCandidates() async {
    final paths = <AppBackupFileCandidate>[];
    for (final path in <String>{
      '/storage/emulated/0/Download',
      '/sdcard/Download',
      '/storage/emulated/0/Documents',
      '/sdcard/Documents',
      '/storage/emulated/0/Android/data/open.pharma.stock/files',
      '/sdcard/Android/data/open.pharma.stock/files',
    }) {
      final directory = Directory(path);
      if (!await directory.exists()) {
        continue;
      }
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isEmpty
              ? entity.path
              : entity.uri.pathSegments.last;
          final lowercase = name.toLowerCase();
          if (lowercase.endsWith('.opsbackup.json') ||
              lowercase.contains('open-pharma-stock-backup')) {
            paths.add(
              AppBackupFileCandidate(
                entity.path,
                name,
                (await entity.stat()).modified,
              ),
            );
          }
        }
      }
    }
    return paths;
  }

  @override
  Future<void> saveDownload(String name, String content) async =>
      writeText(await defaultPath(name), content);
}

AppBackupFileStore createFileStore() => NativeAppBackupFileStore();
