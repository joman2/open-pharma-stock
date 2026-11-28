@JS()
library;

import 'dart:js_interop';

import 'install_service.dart';

@JS('opsPwaInstallStatus')
external JSString _status();

@JS('opsPwaPrompt')
external JSPromise<JSString> _prompt();

class _WebPwaInstallService implements PwaInstallService {
  @override
  Future<PwaInstallStatus> status() async => _parse(_status().toDart);

  @override
  Future<PwaInstallStatus> prompt() async =>
      _parse((await _prompt().toDart).toDart);

  PwaInstallStatus _parse(String value) => switch (value) {
    'installed' => PwaInstallStatus.installed,
    'available' => PwaInstallStatus.available,
    'manual-ios' => PwaInstallStatus.manualIos,
    'manual-browser' => PwaInstallStatus.manualBrowser,
    _ => PwaInstallStatus.unavailable,
  };
}

PwaInstallService createInstallService() => _WebPwaInstallService();
