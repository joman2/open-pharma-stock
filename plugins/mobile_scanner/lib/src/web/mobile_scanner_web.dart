import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mobile_scanner/src/mobile_scanner_view_attributes.dart';
import 'package:mobile_scanner/src/objects/start_options.dart';
import 'package:web/web.dart' as web;

@JS('opsScannerStart')
external JSPromise<JSString> _start(
  web.HTMLVideoElement video,
  JSString options,
  JSFunction callback,
);
@JS('opsScannerStop')
external void _stop(web.HTMLVideoElement video);
@JS('opsScannerSetWindow')
external void _setWindow(web.HTMLVideoElement video, JSString window);
@JS('opsScannerSetTorch')
external JSPromise<JSBoolean?> _setTorch(
    web.HTMLVideoElement video, JSBoolean on);

class MobileScannerWeb extends MobileScannerPlatform {
  static const _viewType = 'open-pharma-stock.mobile-scanner';
  static bool _registered = false;
  static web.HTMLVideoElement? _activeVideo;
  static web.HTMLDivElement? _activeContainer;
  TorchState _torchState = TorchState.unavailable;
  final _captures = StreamController<BarcodeCapture?>.broadcast();
  final _torch = StreamController<TorchState>.broadcast();
  final _zoom = StreamController<double>.broadcast();
  web.HTMLVideoElement? _video;
  Rect? _window;
  int _generation = 0;

  static void registerWith(Registrar registrar) {
    if (!_registered) {
      ui_web.platformViewRegistry.registerViewFactory(_viewType, (_) {
        return _container();
      });
      _registered = true;
    }
    MobileScannerPlatform.instance = MobileScannerWeb();
  }

  /// Vídeo e, por cima, a tela onde o bridge desenha as molduras
  /// (sem passar pelo Flutter, para ficar fluido).
  static web.HTMLDivElement _container() {
    final existing = _activeContainer;
    if (existing != null) return existing;
    final video = _activeVideo ??=
        web.document.createElement('video') as web.HTMLVideoElement;
    final canvas =
        web.document.createElement('canvas') as web.HTMLCanvasElement;
    canvas.className = 'ops-scan-overlay';
    canvas.style
      ..position = 'absolute'
      ..left = '0'
      ..top = '0'
      ..width = '100%'
      ..height = '100%'
      ..pointerEvents = 'none';
    video.style
      ..position = 'absolute'
      ..left = '0'
      ..top = '0';
    final container = web.document.createElement('div') as web.HTMLDivElement;
    container.style
      ..position = 'relative'
      ..width = '100%'
      ..height = '100%'
      ..overflow = 'hidden';
    container
      ..append(video)
      ..append(canvas);
    return _activeContainer = container;
  }

  @override
  Stream<BarcodeCapture?> get barcodesStream => _captures.stream;
  @override
  Stream<TorchState> get torchStateStream => _torch.stream;
  @override
  Stream<double> get zoomScaleStateStream => _zoom.stream;

  @override
  Widget buildCameraView() => const HtmlElementView(viewType: _viewType);

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    final video = _video ??= (_activeVideo ??=
        web.document.createElement('video') as web.HTMLVideoElement);
    video.autoplay = true;
    video.muted = true;
    video.setAttribute('playsinline', 'true');
    // A app desenha as molduras com o mesmo "cover": imagem e cantos batem.
    video.style
      ..objectFit = 'cover'
      ..width = '100%'
      ..height = '100%';
    final generation = ++_generation;
    _torch.add(TorchState.unavailable);
    _zoom.add(1);
    JSString result;
    try {
      result = await _start(
              video,
              jsonEncode({
                'formats':
                    options.formats.map((format) => format.name).toList(),
                'window': _window == null ? null : _rectMap(_window!),
              }).toJS,
              ((JSString value) {
                if (generation != _generation) return;
                final map = jsonDecode(value.toDart) as Map<String, dynamic>;
                // O telemóvel pode anunciar a lanterna só depois de arrancar.
                if (map['torch'] == true &&
                    _torchState == TorchState.unavailable) {
                  _torchState = TorchState.off;
                  _torch.add(_torchState);
                }
                final size = Size((map['videoWidth'] as num).toDouble(),
                    (map['videoHeight'] as num).toDouble());
                final codes = (map['codes'] as List<dynamic>? ?? [map])
                    .cast<Map<String, dynamic>>()
                    .map((code) => _barcode({
                          ...code,
                          'videoWidth': size.width,
                          'videoHeight': size.height
                        }))
                    .whereType<Barcode>()
                    .toList();
                _captures.add(BarcodeCapture(barcodes: codes, size: size));
              }).toJS)
          .toDart;
    } catch (error) {
      throw MobileScannerException(
        errorCode: MobileScannerErrorCode.genericError,
        errorDetails: MobileScannerErrorDetails(message: '$error'),
      );
    }
    final started = jsonDecode(result.toDart) as Map<String, dynamic>;
    _torchState =
        started['torch'] == true ? TorchState.off : TorchState.unavailable;
    _torch.add(_torchState);
    return MobileScannerViewAttributes(
        currentTorchMode: _torchState,
        numberOfCameras: started['numberOfCameras'] as int?,
        size: Size((started['width'] as num).toDouble(),
            (started['height'] as num).toDouble()));
  }

  @override
  Future<void> stop() async {
    _generation++;
    if (_torchState == TorchState.on) _torchState = TorchState.off;
    final video = _video;
    if (video != null) _stop(video);
  }

  @override
  Future<void> dispose() async {
    await stop();
    // The platform singleton is reused by the next scanner controller.
    _window = null;
  }

  @override
  Future<void> updateScanWindow(Rect? window) async {
    _window = window;
    final video = _video;
    if (video != null)
      _setWindow(
          video, jsonEncode(window == null ? null : _rectMap(window)).toJS);
  }

  @override
  Future<void> toggleTorch() async {
    final video = _video;
    if (video == null || _torchState == TorchState.unavailable) {
      _torch.add(_torchState);
      return;
    }
    final next = _torchState != TorchState.on;
    final result = (await _setTorch(video, next.toJS).toDart)?.toDart;
    if (result != null) {
      _torchState = result ? TorchState.on : TorchState.off;
    }
    _torch.add(_torchState);
  }

  @override
  Future<void> resetZoomScale() async => _zoom.add(1);
  @override
  Future<void> setZoomScale(double zoomScale) async => _zoom.add(1);
  @override
  Future<BarcodeCapture?> analyzeImage(String path) =>
      Future.error(UnsupportedError('Image analysis is not available on web.'));

  static Map<String, double> _rectMap(Rect rect) => {
        'left': rect.left,
        'top': rect.top,
        'right': rect.right,
        'bottom': rect.bottom
      };
  Barcode? _barcode(Map<String, dynamic> value) {
    final raw = value['rawValue'] as String?;
    final format = switch (value['format']) {
      'DataMatrix' => BarcodeFormat.dataMatrix,
      'EAN13' => BarcodeFormat.ean13,
      'EAN8' => BarcodeFormat.ean8,
      'UPCA' => BarcodeFormat.upcA,
      'UPCE' => BarcodeFormat.upcE,
      'Code128' => BarcodeFormat.code128,
      'Code39' => BarcodeFormat.code39,
      'ITF' => BarcodeFormat.itf,
      'Codabar' => BarcodeFormat.codabar,
      _ => BarcodeFormat.unknown
    };
    if (raw == null || raw.isEmpty || format == BarcodeFormat.unknown)
      return null;
    final corners =
        (value['corners'] as List<dynamic>? ?? const []).map((point) {
      final map = point as Map<String, dynamic>;
      return Offset((map['x'] as num).toDouble(), (map['y'] as num).toDouble());
    }).toList();
    return Barcode(
        rawValue: raw,
        format: format,
        corners: corners,
        inScanWindow: true,
        size: Size((value['videoWidth'] as num).toDouble(),
            (value['videoHeight'] as num).toDouble()));
  }
}
