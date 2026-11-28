import 'install_service.dart';

class _StubPwaInstallService implements PwaInstallService {
  @override
  Future<PwaInstallStatus> prompt() async => PwaInstallStatus.unavailable;

  @override
  Future<PwaInstallStatus> status() async => PwaInstallStatus.unavailable;
}

PwaInstallService createInstallService() => _StubPwaInstallService();
