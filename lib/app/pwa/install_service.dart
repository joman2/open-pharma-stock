import 'install_service_stub.dart'
    if (dart.library.js_interop) 'install_service_web.dart';

enum PwaInstallStatus {
  installed,
  available,
  manualBrowser,
  manualIos,
  unavailable,
}

abstract class PwaInstallService {
  Future<PwaInstallStatus> status();
  Future<PwaInstallStatus> prompt();
}

PwaInstallService createPwaInstallService() => createInstallService();
