import 'dart:async';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../app/backup/app_backup_service.dart';
import '../../../app/settings/app_settings.dart';
import '../../../app/settings/settings_scope.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/ui/motion.dart';
import '../../../app/qa/app_qa_controller.dart';
import '../../../app/qa/app_qa_scope.dart';
import '../../../app/tour/app_tour_controller.dart';
import '../../../app/tour/app_tour_scope.dart';
import '../../../app/tour/app_tour_state.dart';
import '../../../app/tour/app_tour_targets.dart';
import '../../../app/tour/tour_help_button.dart';
import '../../../core/gs1/gs1_parser.dart';
import '../../../core/gs1/scan_normalizer.dart';
import '../../../core/sound/sound_player.dart';
import '../../../export/cnp_links.dart';
import '../../../export/file_profile.dart';
import '../../../export/file_share.dart';
import '../../../export/inventory_exporter.dart';
import '../../../export/inventory_export_file_store.dart';
import '../../../scanner/mobile_scanner_engine.dart';
import '../../../scanner/scanner_engine.dart';
import 'scanner/overlay_sink.dart';
import 'scanner/snapshot_source.dart';
import 'scanner/scan_overlay.dart';
import 'scanner/scan_tracker.dart';
import '../../../l10n/localized_text.dart';
import '../../medication_catalog/application/lookup_hints.dart';
import '../../medication_catalog/data/catalog_csv_importer.dart';
import '../../medication_catalog/domain/medication_catalog_repository.dart';
import '../../medication_catalog/domain/medication_enrichment_service.dart';
import '../../medication_catalog/domain/models.dart';
import '../domain/inventory_repository.dart';
import '../domain/models.dart';
import 'cnp_sheet.dart';
import 'missing_cnp_page.dart';
import 'read_code_card.dart';
import 'file_profile_editor.dart';
import 'product_detail_page.dart';

enum InventoryTab { products, recentReads }

enum InventoryQuickFilter { all, expiring, unresolved }

enum ExportFormat { csv, json, txt, sifarma }

enum ExportMode { standard, custom, profile }

/// Nome de ficheiro a partir do nome do inventário, sem caracteres que o
/// Windows/Android não aceitam.
String exportFileBaseName(String sessionName) {
  final cleaned = sessionName
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  return cleaned.isEmpty ? 'inventario' : cleaned;
}

enum ScannerVisualState { searching, detected, reading, read, paused, error }

class InventoryPage extends StatefulWidget {
  const InventoryPage({
    super.key,
    required this.repository,
    required this.exporter,
    required this.backupService,
    required this.enrichmentService,
    required this.catalogImporter,
    required this.catalogRepository,
    required this.session,
    this.scannerEngine,
  });

  final InventoryRepository repository;
  final InventoryExporter exporter;
  final AppBackupService backupService;
  final MedicationEnrichmentService enrichmentService;
  final CatalogCsvImporter catalogImporter;
  final MedicationCatalogRepository catalogRepository;
  final InventorySession session;
  final ScannerEngine? scannerEngine;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final List<InventoryItem> _items = [];
  final List<ScanEvent> _events = [];
  final SoundPlayer _soundPlayer = SoundPlayer();
  final TextEditingController _searchController = TextEditingController();
  final Map<String, MedicationResolution> _resolutions = {};

  static const bool _enableFallbackDecoder = true;
  static const bool _debugReturnImage = false;

  bool _isExporting = false;
  bool _scannerOpen = false;
  bool _isPaused = false;
  bool _isRegistering = false;
  bool _autoTorchAttempted = false;
  bool _isSearching = false;
  bool _pausedByLifecycle = false;
  bool _startingScanner = false;

  late ScanMode _scanMode;
  late ScannerEngine _engine;
  late InventorySession _session;
  InventoryTab _activeTab = InventoryTab.products;
  InventoryQuickFilter _activeFilter = InventoryQuickFilter.all;
  StreamSubscription<ScanResult>? _subscription;
  MobileScannerController? _cameraController;
  AppSettingsController? _settings;
  AppTourController? _tourController;
  AppQaController? _qaController;
  ScannerVisualState _scannerVisualState = ScannerVisualState.searching;
  String _scannerStatusTitle = 'A procurar';
  String _scannerFeedbackText = '';
  final ScanTracker _tracker = ScanTracker();

  /// Abre/fecha a câmara a deslizar (0 = fechada, 1 = aberta).
  late final AnimationController _scannerReveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 260),
  );
  final List<TrackedCode> _pendingLinear = [];

  /// Fotos tiradas no momento da leitura, à espera do registo (por código).
  final Map<String, ({Future<List<int>?> jpeg, String seenWith})>
  _pendingSnapshots = {};

  Timer? _linearSettleTimer;
  Future<void> _scanJobs = Future.value();
  late final ValueNotifier<_ScannerOverlayViewState> _scannerOverlay;
  Timer? _scannerStatusResetTimer;
  VoidCallback? _cameraControllerListener;
  DateTime? _scannerStatusHoldUntil;

  static const Duration _scannerStartTimeout = kIsWeb
      ? Duration(seconds: 30)
      : Duration(milliseconds: 1200);

  /// Tempo para juntar caixas iguais que entram juntas na imagem.
  static const Duration _linearSettleDelay = Duration(milliseconds: 280);

  /// Quando se viu, por GTIN, o DataMatrix de uma caixa. O código de barras
  /// da mesma caixa visto perto disto é a mesma embalagem: conta pelo
  /// DataMatrix e não pergunta nada.
  final Map<String, DateTime> _dataMatrixSeenAt = {};
  static const Duration _sameBoxWindow = Duration(seconds: 3);

  static final RegExp _sevenDigits = RegExp(r'^\d{7}$');

  /// DataMatrix com número de série (AI 21): cada caixa é única.
  static bool _hasSerial(String raw) =>
      (Gs1Parser().parse(raw).serialNumber ?? '').isNotEmpty;

  /// Caixas sem CNP vistas há pouco (por código de produto). O código de
  /// barras "CNP" (7 dígitos) lido logo a seguir é dessa mesma caixa.
  final Map<String, DateTime> _noCnpSeenAt = {};
  static const Duration _cnpBarcodeWindow = Duration(seconds: 15);

  /// Última vez que cada produto foi tratado (contado, CNP escrito ou "Não
  /// contar"). O código "CNP" da mesma caixa lido logo a seguir não conta.
  final Map<String, DateTime> _boxDoneAt = {};

  bool _boxDoneRecently(String productCode) {
    final at = _boxDoneAt[productCode];
    return at != null && DateTime.now().difference(at) <= _cnpBarcodeWindow;
  }

  bool _productHasCnp(String productCode) =>
      widget.exporter.cnpLinks?.cnpFor(productCode) != null ||
      widget.exporter.cnpByProductFrom(_events)[productCode] != null;

  /// Tamanho da pré-visualização da câmara (para marcar o código na foto).
  Size _lastPreviewSize = Size.zero;

  /// "1 de 2" para cada código sem CNP visto na mesma imagem.
  final Map<String, String> _cnpProgress = {};

  /// Estimativa rápida (sem base de dados) de que este código vai pedir CNP.
  bool _needsCnpQuick(String raw) {
    if (_sevenDigits.hasMatch(raw) || cnpFromGs1(raw) != null) return false;
    final normalized = normalizeScan(raw);
    if (normalized.codeType != CodeType.gtin &&
        normalized.codeType != CodeType.ean) {
      return false;
    }
    return !_productHasCnp(normalized.productCode);
  }

  bool _noCnpBoxSeenRecently() {
    final now = DateTime.now();
    return _noCnpSeenAt.entries.any(
      (entry) =>
          now.difference(entry.value) <= _cnpBarcodeWindow &&
          !_productHasCnp(entry.key),
    );
  }

  bool _dataMatrixSeenRecently(String productCode) {
    final seen = _dataMatrixSeenAt[productCode];
    return seen != null && DateTime.now().difference(seen) <= _sameBoxWindow;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings ??= SettingsScope.of(context);
    final nextQaController = AppQaScope.maybeOf(context);
    if (_qaController != nextQaController) {
      _unregisterQaActions();
      _qaController = nextQaController;
      _registerQaActions();
    }
    final nextTourController = AppTourScope.maybeOf(context);
    if (_tourController != nextTourController) {
      _unregisterTourActions();
      _tourController = nextTourController;
      _registerTourActions();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        if (_scannerOpen && !_isPaused && _pausedByLifecycle) {
          unawaited(_resumeScannerAfterLifecycle());
        }
        return;
      case AppLifecycleState.inactive:
        // No browser, "inactive" é só perder o foco (aviso de permissão,
        // cortina de notificações): desligar e religar a câmara aí falha
        // em muitos Android. Só pausa quando a página fica escondida.
        if (kIsWeb) {
          return;
        }
        if (_scannerOpen && !_isPaused && !_pausedByLifecycle) {
          unawaited(_pauseScannerForLifecycle());
        }
        return;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        if (_scannerOpen && !_isPaused && !_pausedByLifecycle) {
          unawaited(_pauseScannerForLifecycle());
        }
        return;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = widget.session;
    _scanMode = ScanMode.dataMatrix;
    _engine =
        widget.scannerEngine ??
        MobileScannerEngine(
          mode: _scanMode,
          barcodeRepeatInterval: Duration(
            seconds: _settings?.value.barcodeRepeatIntervalSeconds ?? 5,
          ),
          enableFallbackDecoder: _enableFallbackDecoder,
          debugReturnImage: _debugReturnImage,
        );
    _scannerOverlay = ValueNotifier(
      _ScannerOverlayViewState(
        visualState: _scannerVisualState,
        title: _scannerStatusTitle,
        modeHint: _modeHelperLabel,
        feedbackText: _scannerFeedbackText,
      ),
    );
    _bindEngine();
    if (overlayDrawnByBrowser) {
      _tracker.addListener(
        () => pushOverlayTracks(scanTracksJson(_tracker.tracks)),
      );
    }
    _searchController.addListener(() {
      if (mounted) {
        setState(() {});
      }
    });
    unawaited(_reloadInventoryData());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final settings = _settings?.value;
      if (settings == null || !mounted) {
        return;
      }
      _applyInitialSettings(settings);
    });
  }

  int get _totalReads => _events.where((event) => !event.isDeleted).length;

  MedicationResolution? _resolutionForCode(String code, String codeType) {
    return _resolutions['$codeType|$code'];
  }

  String get _latestReadLabel {
    if (_events.isEmpty) {
      return '—';
    }
    final event = _events.first;
    final resolution = _resolutionForCode(event.productCode, event.codeType);
    return resolution?.medication?.entry.displayName ?? event.productCode;
  }

  String get _searchQuery => _searchController.text.trim().toLowerCase();

  List<InventoryItem> get _filteredItems {
    final statsByCode = _eventStatsByCode;
    return _items.where((item) {
      final queryMatch =
          _searchQuery.isEmpty ||
          item.productCode.toLowerCase().contains(_searchQuery) ||
          item.codeType.toLowerCase().contains(_searchQuery) ||
          (_resolutionForCode(item.productCode, item.codeType)
                  ?.medication
                  ?.entry
                  .displayName
                  .toLowerCase()
                  .contains(_searchQuery) ??
              false) ||
          (_resolutionForCode(item.productCode, item.codeType)
                  ?.medication
                  ?.entry
                  .activeSubstance
                  ?.toLowerCase()
                  .contains(_searchQuery) ??
              false) ||
          (_resolutionForCode(item.productCode, item.codeType)
                  ?.medication
                  ?.entry
                  .strength
                  ?.toLowerCase()
                  .contains(_searchQuery) ??
              false) ||
          (_resolutionForCode(item.productCode, item.codeType)
                  ?.medication
                  ?.entry
                  .pharmaceuticalForm
                  ?.toLowerCase()
                  .contains(_searchQuery) ??
              false) ||
          (_resolutionForCode(item.productCode, item.codeType)
                  ?.medication
                  ?.entry
                  .presentation
                  ?.toLowerCase()
                  .contains(_searchQuery) ??
              false);
      if (!queryMatch) {
        return false;
      }
      switch (_activeFilter) {
        case InventoryQuickFilter.all:
          return true;
        case InventoryQuickFilter.expiring:
          return _isExpiring(statsByCode[item.productCode]?.expiry);
        case InventoryQuickFilter.unresolved:
          return !(_resolutionForCode(
                item.productCode,
                item.codeType,
              )?.isResolved ??
              false);
      }
    }).toList();
  }

  List<ScanEvent> get _filteredEvents {
    return _events.where((event) {
      final queryMatch =
          _searchQuery.isEmpty ||
          event.productCode.toLowerCase().contains(_searchQuery) ||
          (event.serialNumber ?? '').toLowerCase().contains(_searchQuery) ||
          (event.lot ?? '').toLowerCase().contains(_searchQuery) ||
          (_resolutionForCode(event.productCode, event.codeType)
                  ?.medication
                  ?.entry
                  .displayName
                  .toLowerCase()
                  .contains(_searchQuery) ??
              false) ||
          (_resolutionForCode(event.productCode, event.codeType)
                  ?.medication
                  ?.entry
                  .activeSubstance
                  ?.toLowerCase()
                  .contains(_searchQuery) ??
              false);
      if (!queryMatch) {
        return false;
      }
      switch (_activeFilter) {
        case InventoryQuickFilter.all:
          return true;
        case InventoryQuickFilter.expiring:
          return _isExpiring(event.expiry);
        case InventoryQuickFilter.unresolved:
          return !(_resolutionForCode(
                event.productCode,
                event.codeType,
              )?.isResolved ??
              false);
      }
    }).toList();
  }

  Map<String, _EventSummary> get _eventStatsByCode {
    final summary = <String, _EventSummary>{};
    for (final event in _events) {
      if (event.isDeleted) {
        continue;
      }
      summary.putIfAbsent(
        event.productCode,
        () => _EventSummary(latestScanAt: event.createdAt),
      );
      final current = summary[event.productCode]!;
      summary[event.productCode] = current.copyWith(
        latestScanAt: event.createdAt.isAfter(current.latestScanAt)
            ? event.createdAt
            : current.latestScanAt,
        expiry: current.expiry ?? event.expiry,
        lot: current.lot ?? event.lot,
      );
    }
    return summary;
  }

  void _bindEngine() {
    _cameraControllerListener?.call();
    if (_engine is MobileScannerEngine) {
      _cameraController = (_engine as MobileScannerEngine).controller;
      final listener = _handleCameraControllerChanged;
      _cameraController!.addListener(listener);
      _cameraControllerListener = () {
        _cameraController?.removeListener(listener);
      };
    } else {
      _cameraController = null;
      _cameraControllerListener = null;
    }
    _subscription = _engine.scans.listen(_handleScan);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unregisterQaActions();
    _unregisterTourActions();
    _scannerStatusResetTimer?.cancel();
    _linearSettleTimer?.cancel();
    _tracker.dispose();
    _scannerReveal.dispose();
    _cameraControllerListener?.call();
    _subscription?.cancel();
    unawaited(_engine.stop());
    if (_engine is MobileScannerEngine) {
      unawaited((_engine as MobileScannerEngine).dispose());
    }
    _scannerOverlay.dispose();
    _searchController.dispose();
    _soundPlayer.dispose();
    super.dispose();
  }

  Future<void> _applyInitialSettings(AppSettingsState settings) async {
    if (_engine is MobileScannerEngine) {
      (_engine as MobileScannerEngine).setBarcodeRepeatInterval(
        Duration(seconds: settings.barcodeRepeatIntervalSeconds),
      );
    }
    if (settings.openScannerOnSessionEntry) {
      await _openScanner();
    }
  }

  void _handleCameraControllerChanged() {
    final controller = _cameraController;
    if (controller == null || !mounted) {
      return;
    }
    final state = controller.value;
    final error = state.error;
    if (error != null) {
      _scannerLog(
        'camera_error code=${error.errorCode.name} '
        'message=${error.errorDetails?.message ?? ''}',
      );
      _setScannerVisualState(
        ScannerVisualState.error,
        title: 'Câmara indisponível',
        feedback: _describeScannerError(error),
        keepFor: const Duration(seconds: 3),
      );
    } else if (_scannerOpen && !_isPaused && !_pausedByLifecycle) {
      if (state.isRunning &&
          (_scannerVisualState == ScannerVisualState.paused ||
              _scannerVisualState == ScannerVisualState.error)) {
        _setScannerVisualState(
          ScannerVisualState.searching,
          title: 'A procurar',
          feedback: '',
        );
      }
    }
  }

  Future<void> _pauseScannerForLifecycle() async {
    _pausedByLifecycle = true;
    _tracker.clear();
    await _engine.stop();
    if (!mounted) {
      return;
    }
    _setScannerVisualState(
      ScannerVisualState.paused,
      title: 'Scanner em pausa',
      feedback: 'A app ficou em segundo plano.',
    );
  }

  Future<void> _resumeScannerAfterLifecycle() async {
    await _startScannerEngine();
    if (!mounted) {
      return;
    }
    setState(() {
      _pausedByLifecycle = false;
    });
    _setScannerVisualState(
      ScannerVisualState.searching,
      title: 'A procurar',
      feedback: '',
    );
  }

  void _registerTourActions() {
    final controller = _tourController;
    if (controller == null) {
      return;
    }
    controller.registerAction(AppTourActionId.openScanner, _openScannerForTour);
    controller.registerAction(AppTourActionId.closeScanner, _closeScanner);
    controller.registerAction(
      AppTourActionId.showProductsTab,
      _showProductsTab,
    );
    controller.registerAction(AppTourActionId.openExport, _openExportForTour);
  }

  void _registerQaActions() {
    final controller = _qaController;
    if (controller == null) {
      return;
    }
    controller.registerAction(
      AppQaActionId.inventoryOpenExport,
      (_) => _openExportForTour(),
    );
    controller.registerAction(AppQaActionId.inventoryOpenFirstProductDetail, (
      _,
    ) async {
      if (_items.isEmpty) {
        await _reloadInventoryData();
      }
      if (!mounted || _items.isEmpty) {
        return;
      }
      if (_scannerOpen) {
        await _closeScanner();
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ProductDetailPage(
            repository: widget.repository,
            enrichmentService: widget.enrichmentService,
            session: widget.session,
            item: _items.first,
            cnpLinks: widget.exporter.cnpLinks,
          ),
        ),
      );
    });
  }

  void _unregisterQaActions() {
    final controller = _qaController;
    if (controller == null) {
      return;
    }
    controller.unregisterAction(AppQaActionId.inventoryOpenExport);
    controller.unregisterAction(AppQaActionId.inventoryOpenFirstProductDetail);
  }

  void _unregisterTourActions() {
    final controller = _tourController;
    if (controller == null) {
      return;
    }
    controller.unregisterAction(AppTourActionId.openScanner);
    controller.unregisterAction(AppTourActionId.closeScanner);
    controller.unregisterAction(AppTourActionId.showProductsTab);
    controller.unregisterAction(AppTourActionId.openExport);
  }

  Future<void> _openScannerForTour() async {
    if (_scannerOpen) {
      return;
    }
    await _openScanner();
  }

  Future<void> _showProductsTab() async {
    if (!mounted) {
      return;
    }
    setState(() {
      _activeTab = InventoryTab.products;
    });
  }

  Future<void> _openExportForTour() async {
    if (_isExporting) {
      return;
    }
    // A câmara não fica ligada por baixo da exportação.
    if (_scannerOpen) {
      await _closeScanner();
    }
    if (!mounted) {
      return;
    }
    unawaited(_openExportFlow());
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    _tourController?.markPageVisible(AppTourPage.export);
  }

  Future<void> _loadItems() async {
    final items = await widget.repository.listItems(widget.session.id);
    if (!mounted) {
      return;
    }
    setState(() {
      _items
        ..clear()
        ..addAll(items);
    });
  }

  Future<void> _loadEvents() async {
    final events = await widget.repository.listRecentEvents(widget.session.id);
    if (!mounted) {
      return;
    }
    setState(() {
      _events
        ..clear()
        ..addAll(events);
    });
  }

  Future<void> _reloadInventoryData({bool triggerBackground = true}) async {
    await Future.wait([_loadItems(), _loadEvents()]);
    await _refreshResolutions(triggerBackground: triggerBackground);
  }

  Future<void> _refreshResolutions({bool triggerBackground = true}) async {
    final next = <String, MedicationResolution>{};
    final pending = <String, List<LookupHint>>{};

    for (final item in _items) {
      final hints = _lookupHintsForProduct(item.productCode, item.codeType);
      final resolution = await widget.enrichmentService.resolveNow(hints);
      next['${item.codeType}|${item.productCode}'] = resolution;
      if (triggerBackground && !resolution.isResolved) {
        final key = LookupHints.bestInfarmedLookupKey(hints);
        if (key != null) {
          pending[key] = hints;
        }
      }
    }

    for (final event in _events) {
      final key = '${event.codeType}|${event.productCode}';
      if (next.containsKey(key)) {
        continue;
      }
      final hints = LookupHints.fromScanEvent(event);
      final resolution = await widget.enrichmentService.resolveNow(hints);
      next[key] = resolution;
      if (triggerBackground && !resolution.isResolved) {
        final pendingKey = LookupHints.bestInfarmedLookupKey(hints);
        if (pendingKey != null) {
          pending[pendingKey] = hints;
        }
      }
    }

    if (mounted) {
      setState(() {
        _resolutions
          ..clear()
          ..addAll(next);
      });
    }

    if (triggerBackground) {
      for (final hints in pending.values) {
        unawaited(_ensureBackgroundEnrichment(hints));
      }
    }
  }

  List<LookupHint> _lookupHintsForProduct(String productCode, String codeType) {
    final event = _events.lastWhere(
      (candidate) =>
          candidate.productCode == productCode &&
          candidate.codeType == codeType,
      orElse: () => ScanEvent(
        id: '',
        sessionId: widget.session.id,
        productCode: productCode,
        codeType: codeType,
        raw: productCode,
        serialNumber: null,
        lot: null,
        expiry: null,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
        isDeleted: false,
      ),
    );
    if (event.id.isEmpty) {
      return LookupHints.fromRaw(
        productCode,
        productCode: productCode,
        codeType: codeType,
      );
    }
    return LookupHints.fromScanEvent(event);
  }

  Future<void> _ensureBackgroundEnrichment(List<LookupHint> hints) async {
    await widget.enrichmentService.ensureEnrichedInBackground(hints);
    if (!mounted) {
      return;
    }
    await _refreshResolutions(triggerBackground: false);
  }

  // ignore: unused_element
  Future<void> _changeScanMode(
    ScanMode mode, {
    bool persistPreference = true,
  }) async {
    if (_scanMode == mode) {
      return;
    }
    if (_engine is MobileScannerEngine) {
      (_engine as MobileScannerEngine).setMode(mode);
    } else {
      final wasOpen = _scannerOpen;
      final shouldRestart = wasOpen && !_isPaused;
      if (wasOpen) {
        await _engine.stop();
      }

      await _subscription?.cancel();
      if (_engine is MobileScannerEngine) {
        await (_engine as MobileScannerEngine).dispose();
      }

      _engine = MobileScannerEngine(
        mode: mode,
        barcodeRepeatInterval: Duration(
          seconds: _settings?.value.barcodeRepeatIntervalSeconds ?? 5,
        ),
        enableFallbackDecoder: _enableFallbackDecoder,
        debugReturnImage: _debugReturnImage,
      );
      _bindEngine();

      if (shouldRestart) {
        await _startScannerEngine();
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _scanMode = mode;
      _autoTorchAttempted = false;
    });
    _setScannerVisualState(
      _isPaused || _pausedByLifecycle
          ? ScannerVisualState.paused
          : ScannerVisualState.searching,
      title: _isPaused || _pausedByLifecycle
          ? 'Scanner em pausa'
          : 'A procurar',
      feedback: _isPaused || _pausedByLifecycle
          ? 'Retome para continuar a leitura.'
          : '',
    );

    if (persistPreference) {
      await _settings?.setPreferredScanMode(mode);
    }
  }

  Future<void> _handleScan(ScanResult result) async {
    if (!_scannerOpen || _isPaused || _pausedByLifecycle || _isRegistering) {
      return;
    }
    _isRegistering = true;

    try {
      final acceptedEvents = <ScanEvent>[];
      final normalized = await widget.repository.resolveProduct(
        sessionId: widget.session.id,
        raw: result.raw,
        formatHint: result.format,
      );
      _isRegistering = false;
      final hasCnp = await _ensureCnp(normalized, const [], raw: result.raw);
      _isRegistering = true;
      if (!hasCnp || !mounted) {
        return;
      }
      final isDataMatrix = result.format == 'DATA_MATRIX';
      final existingQuantity = _items
          .where(
            (item) =>
                item.productCode == normalized.productCode &&
                item.codeType == normalized.codeType,
          )
          .fold<int>(0, (total, item) => total + item.qty);
      var requestedTotal = existingQuantity + 1;
      if (!isDataMatrix && existingQuantity > 0) {
        final toAdd = await _askBarcodeQuantity(
          name: _displayNameFor(normalized.productCode, normalized.codeType),
          code: result.raw,
          alreadyCounted: existingQuantity,
          inView: 1,
        );
        if (toAdd == null) {
          return;
        }
        requestedTotal = existingQuantity + toAdd;
      }
      final additions = isDataMatrix
          ? 1
          : (requestedTotal - existingQuantity).clamp(0, 999);
      if (additions == 0) {
        _setScannerVisualState(
          ScannerVisualState.searching,
          title: 'A procurar',
          feedback: 'Quantidade mantida.',
        );
        return;
      }
      var duplicateSerial = false;
      var relinked = false;
      for (var index = 0; index < additions; index += 1) {
        final outcome = await widget.repository.registerScan(
          sessionId: widget.session.id,
          raw: result.raw,
          formatHint: result.format,
        );
        relinked = relinked || outcome.relinked > 0;
        if (outcome.wasDuplicateSerial) {
          duplicateSerial = true;
          break;
        }
        if (outcome.event != null) {
          acceptedEvents.add(outcome.event!);
        }
      }

      if (!mounted) {
        return;
      }

      if (duplicateSerial) {
        _setScannerVisualState(
          ScannerVisualState.error,
          title: 'Código repetido',
          feedback: 'A embalagem já foi registada neste inventário.',
          keepFor: const Duration(seconds: 2),
        );
        return;
      }

      if (acceptedEvents.isEmpty && !duplicateSerial) {
        await _reloadInventoryData();
        _setScannerVisualState(
          ScannerVisualState.error,
          title: 'Código não reconhecido',
          feedback: 'A leitura não produziu um registo válido.',
          keepFor: const Duration(seconds: 2),
        );
        return;
      }

      unawaited(_learnCnp(acceptedEvents));
      if (relinked) {
        await Future.wait([_loadItems(), _loadEvents()]);
        if (!mounted) {
          return;
        }
      } else {
        _applyAcceptedScans(acceptedEvents);
      }
      final registeredCount = acceptedEvents.length;
      _setScannerVisualState(
        ScannerVisualState.read,
        title: registeredCount > 1
            ? context.trFormat(r'Lido x$registeredCount', {
                'registeredCount': registeredCount,
              })
            : 'Lido',
        feedback: registeredCount > 1
            ? context.trFormat(r'Leitura registada com quantidade x$count.', {
                'count': registeredCount,
              })
            : 'Leitura registada.',
        keepFor: const Duration(milliseconds: 1400),
      );

      if (_settings?.value.soundOnRead ?? true) {
        await _soundPlayer.playScanAccepted();
      }
      unawaited(_refreshResolutions(triggerBackground: true));
    } finally {
      _isRegistering = false;
    }
  }

  void _applyAcceptedScans(List<ScanEvent> events) {
    setState(() {
      for (final event in events) {
        _events
          ..removeWhere((existing) => existing.id == event.id)
          ..insert(0, event);
        if (_events.length > 50) {
          _events.removeRange(50, _events.length);
        }

        final index = _items.indexWhere(
          (item) =>
              item.productCode == event.productCode &&
              item.codeType == event.codeType,
        );
        if (index == -1) {
          _items.insert(
            0,
            InventoryItem(
              id: '${event.productCode}|${event.codeType}',
              sessionId: event.sessionId,
              productCode: event.productCode,
              codeType: event.codeType,
              qty: 1,
              lastScanAt: event.createdAt,
            ),
          );
        } else {
          final current = _items.removeAt(index);
          _items.insert(
            0,
            InventoryItem(
              id: current.id,
              sessionId: current.sessionId,
              productCode: current.productCode,
              codeType: current.codeType,
              qty: current.qty + 1,
              lastScanAt: event.createdAt,
            ),
          );
        }
      }
    });
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1200),
        ),
      );
  }

  String get _modeHelperLabel =>
      'Aponte para o Data Matrix ou código de barras dentro da área visível.';

  Future<bool> _startScannerEngine() async {
    await _engine.start();
    final controller = _cameraController;
    if (controller == null) {
      return true;
    }
    final state = await _waitForScannerReady(controller);
    if (state.isRunning) {
      await _applyAutoTorchIfNeeded();
      return true;
    }
    final error = state.error;
    _scannerLog(
      'start_failed code=${error?.errorCode.name ?? 'unknown'} '
      'message=${error?.errorDetails?.message ?? ''}',
    );
    if (mounted) {
      _setScannerVisualState(
        ScannerVisualState.error,
        title: 'Falha ao abrir a câmara',
        feedback: _describeScannerError(error),
        keepFor: const Duration(seconds: 3),
      );
    }
    return false;
  }

  Future<MobileScannerState> _waitForScannerReady(
    MobileScannerController controller,
  ) async {
    final initialState = controller.value;
    if (initialState.isRunning || initialState.error != null) {
      return initialState;
    }

    final completer = Completer<MobileScannerState>();

    void listener() {
      final next = controller.value;
      if (!completer.isCompleted &&
          (next.isRunning || next.error != null || !mounted)) {
        completer.complete(next);
      }
    }

    controller.addListener(listener);
    try {
      return await completer.future.timeout(
        _scannerStartTimeout,
        onTimeout: () => controller.value,
      );
    } finally {
      controller.removeListener(listener);
    }
  }

  Future<void> _openSessionSettingsSheet() async {
    await showAppBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        return _SessionSettingsSheet(
          barcodeQuantityPromptEnabled: _session.barcodeQuantityPromptEnabled,
          onBarcodeQuantityPromptChanged: _setSessionBarcodeQuantityPrompt,
        );
      },
    );
  }

  void _setScannerVisualState(
    ScannerVisualState state, {
    required String title,
    required String feedback,
    Duration? keepFor,
  }) {
    final now = DateTime.now();
    final holdUntil = _scannerStatusHoldUntil;
    final canOverrideHeldState =
        state == ScannerVisualState.paused || state == ScannerVisualState.error;
    final isTransientState =
        state == ScannerVisualState.searching ||
        state == ScannerVisualState.detected;
    if (holdUntil != null &&
        now.isBefore(holdUntil) &&
        isTransientState &&
        !canOverrideHeldState &&
        (_scannerVisualState == ScannerVisualState.read ||
            _scannerVisualState == ScannerVisualState.error)) {
      return;
    }
    final changed =
        _scannerVisualState != state ||
        _scannerStatusTitle != title ||
        _scannerFeedbackText != feedback;
    _scannerStatusResetTimer?.cancel();
    if (!mounted) {
      return;
    }
    _scannerVisualState = state;
    _scannerStatusTitle = title;
    _scannerFeedbackText = feedback;
    if (changed) {
      _publishScannerOverlay();
    }
    if (keepFor == null) {
      _scannerStatusHoldUntil = null;
      return;
    }
    _scannerStatusHoldUntil = now.add(keepFor);
    _scannerStatusResetTimer = Timer(keepFor, () {
      if (!mounted || !_scannerOpen) {
        return;
      }
      _scannerStatusHoldUntil = null;
      _setScannerVisualState(
        _isPaused || _pausedByLifecycle
            ? ScannerVisualState.paused
            : ScannerVisualState.searching,
        title: _isPaused || _pausedByLifecycle
            ? 'Scanner em pausa'
            : 'A procurar',
        feedback: _isPaused || _pausedByLifecycle
            ? 'Retome para continuar a leitura.'
            : '',
      );
    });
  }

  String _describeScannerError(MobileScannerException? error) {
    if (error == null) {
      return 'Confirme a permissão e tente novamente.';
    }
    final message = error.errorDetails?.message;
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'A app precisa de permissão de câmara para ler códigos.';
      case MobileScannerErrorCode.unsupported:
        return 'Este dispositivo não suporta o scanner atual.';
      case MobileScannerErrorCode.controllerDisposed:
      case MobileScannerErrorCode.controllerUninitialized:
      case MobileScannerErrorCode.controllerAlreadyInitialized:
      case MobileScannerErrorCode.genericError:
        return message?.isNotEmpty == true
            ? message!
            : 'O scanner falhou ao iniciar corretamente.';
    }
  }

  void _scannerLog(String message) {
    debugPrint('[inventory-scanner] $message');
  }

  Future<void> _toggleScanner() async {
    if (_scannerOpen) {
      await _closeScanner();
    } else {
      await _openScanner();
    }
  }

  /// A câmara desliza logo para o ecrã; o vídeo aparece quando arrancar.
  Future<void> _openScanner() async {
    if (_scannerOpen || _startingScanner) {
      return;
    }
    _startingScanner = true;
    _tracker.clear();
    setState(() {
      _scannerOpen = true;
      _isPaused = false;
      _pausedByLifecycle = false;
      _autoTorchAttempted = false;
    });
    _setScannerVisualState(
      ScannerVisualState.searching,
      title: 'A abrir a câmara',
      feedback: '',
    );
    unawaited(_scannerReveal.forward());
    final started = await _startScannerEngine();
    _startingScanner = false;
    if (!mounted) {
      return;
    }
    if (!started) {
      await _scannerReveal.reverse();
      if (mounted) {
        setState(() => _scannerOpen = false);
      }
      return;
    }
    _setScannerVisualState(
      ScannerVisualState.searching,
      title: 'A procurar',
      feedback: '',
    );
  }

  /// A câmara recolhe a deslizar e só depois desliga.
  Future<void> _closeScanner() async {
    if (_scannerOpen && mounted) {
      await _scannerReveal.reverse();
    }
    await _engine.stop();
    _linearSettleTimer?.cancel();
    _linearSettleTimer = null;
    _pendingLinear.clear();
    _tracker.clear();
    if (!mounted) {
      return;
    }
    setState(() {
      _scannerOpen = false;
      _isPaused = false;
      _pausedByLifecycle = false;
      _autoTorchAttempted = false;
    });
    _publishScannerOverlay();
  }

  Future<void> _applyAutoTorchIfNeeded() async {
    final controller = _cameraController;
    final settings = _settings?.value;
    if (controller == null ||
        settings == null ||
        !settings.autoTorch ||
        _autoTorchAttempted) {
      return;
    }
    _autoTorchAttempted = true;
    final state = controller.value;
    if (state.torchState == TorchState.unavailable ||
        state.torchState == TorchState.on) {
      return;
    }
    await controller.toggleTorch();
  }

  Future<void> _setSessionBarcodeQuantityPrompt(bool enabled) async {
    final updated = await widget.repository.updateSessionBarcodeQuantityPrompt(
      widget.session.id,
      enabled,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _session = updated;
    });
    _showSnack(
      enabled
          ? 'Inventário: quantidade em barras ativa'
          : 'Inventário: quantidade em barras desativada',
    );
  }

  Future<void> _deleteEvent(ScanEvent event) async {
    if (event.isDeleted) {
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          title: const Text('Apagar leitura'),
          content: const Text(
            'Tem a certeza que deseja apagar esta leitura? Esta ação não pode ser anulada.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Apagar'),
            ),
          ],
        );
      },
    );
    if (confirm != true) {
      return;
    }
    final deleted = await widget.repository.deleteEvent(event.id);
    if (deleted) {
      await _reloadInventoryData();
      _showSnack('Leitura apagada');
    }
  }

  Future<void> _confirmDeleteSession() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          title: const Text('Apagar inventário'),
          content: Text(
            context.trFormat(
              r'Tem a certeza que deseja apagar "$name"? Todos os eventos serão removidos.',
              {'name': widget.session.name},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Apagar'),
            ),
          ],
        );
      },
    );
    if (confirm != true) {
      return;
    }
    await widget.repository.deleteSession(widget.session.id);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openExportFlow() async {
    if (_isExporting) {
      return;
    }
    setState(() {
      _isExporting = true;
    });

    final settings = _settings?.value;
    final initialFormat = _mapExportPreference(
      settings?.exportPreference ?? ExportPreference.csv,
    );
    final initialTemplate =
        settings?.customTxtTemplate ??
        AppSettingsState.defaultCustomTxtTemplate;

    if (!(settings?.previewBeforeSaving ?? true)) {
      await _saveExport(initialFormat, ExportMode.standard, initialTemplate);
      if (mounted) {
        setState(() {
          _isExporting = false;
        });
      }
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExportFlowPage(
          sessionName: widget.session.name,
          itemCount: _items.length,
          initialFormat: initialFormat,
          initialMode: ExportMode.standard,
          initialTemplate: initialTemplate,
          buildPreview: _buildExportPreview,
          onSave: _saveExport,
          onShare: (format, mode, template) =>
              _saveExport(format, mode, template, share: true),
          onTemplateSaved: (template) async {
            await _settings?.setCustomTxtTemplate(template);
          },
          onPreferredFormatChanged: (format) async {
            await _settings?.setExportPreference(_mapExportFormat(format));
          },
          sifarmaProfile:
              _settings?.value.sifarmaProfile ?? FileProfile.sifarma,
          onSifarmaProfileChanged: (profile) async {
            await _settings?.setSifarmaProfile(profile);
          },
          fileProfiles:
              _settings?.value.fileProfiles ?? FileProfile.defaultProfiles,
          selectedFileProfileId: _settings?.value.selectedFileProfile.id ?? '',
          onFileProfileSaved: (profile) async {
            await _settings?.saveFileProfile(profile);
          },
          onFileProfileDeleted: (id) async {
            await _settings?.deleteFileProfile(id);
          },
          onFileProfileSelected: (id) async {
            await _settings?.selectFileProfile(id);
          },
        ),
      ),
    );

    if (mounted) {
      setState(() {
        _isExporting = false;
      });
    }
  }

  Future<String> _buildExportPreview(
    ExportFormat format,
    ExportMode mode,
    String template,
  ) async {
    if (mode == ExportMode.custom) {
      return widget.exporter.buildCustomPreview(widget.session.id, template);
    }
    if (mode == ExportMode.profile) {
      return widget.exporter.exportFixedWidth(
        widget.session.id,
        _settings?.value.selectedFileProfile ?? FileProfile.fallback,
      );
    }
    switch (format) {
      case ExportFormat.csv:
        return widget.exporter.exportCsv(widget.session.id);
      case ExportFormat.json:
        return widget.exporter.exportJson(widget.session.id);
      case ExportFormat.txt:
        return widget.exporter.exportTxt(widget.session.id);
      case ExportFormat.sifarma:
        return widget.exporter.exportFixedWidth(
          widget.session.id,
          _settings?.value.sifarmaProfile ?? FileProfile.sifarma,
          onlyCnp: true,
        );
    }
  }

  /// Transfere o ficheiro (Transferências) ou, com [share], abre a folha de
  /// partilha do telemóvel (Gmail, WhatsApp, Drive). Devolve o que
  /// aconteceu, para a página dizer só o que foi mesmo feito.
  Future<ExportOutcome> _saveExport(
    ExportFormat format,
    ExportMode mode,
    String template, {
    bool share = false,
  }) async {
    final profile = mode == ExportMode.profile
        ? _settings?.value.selectedFileProfile
        : format == ExportFormat.sifarma
        ? (_settings?.value.sifarmaProfile ?? FileProfile.sifarma)
        : null;
    final onlyCnp =
        mode != ExportMode.profile && format == ExportFormat.sifarma;
    if (profile != null &&
        !await _confirmSkippedProducts(profile, onlyCnp: onlyCnp)) {
      return ExportOutcome.cancelled;
    }
    final content = await _buildExportPreview(format, mode, template);
    final profileExtension = mode == ExportMode.profile
        ? _settings?.value.selectedFileProfile.extension
        : null;
    final extension =
        profileExtension ??
        switch (format) {
          ExportFormat.csv => 'csv',
          ExportFormat.json => 'json',
          ExportFormat.txt || ExportFormat.sifarma => 'txt',
        };
    // O ficheiro tem o nome do inventário (inventário), ex.: "Prateleira A.txt".
    final fileName = '${exportFileBaseName(widget.session.name)}.$extension';
    final mimeType = extension == 'csv' ? 'text/csv' : 'text/plain';
    if (share) {
      switch (await shareTextFile(fileName, content, mimeType)) {
        case ShareOutcome.shared:
          return ExportOutcome.shared;
        case ShareOutcome.cancelled:
          return ExportOutcome.cancelled;
        case ShareOutcome.unsupported:
        case ShareOutcome.failed:
          break; // Sem partilha: transfere.
      }
    }
    String target = fileName;
    if (!kIsWeb) {
      final location = await getSaveLocation(suggestedName: fileName);
      if (location == null) {
        return ExportOutcome.cancelled;
      }
      target = location.path;
    }
    // No browser não há diálogo "guardar como": o nome vai no download.
    await createInventoryExportFileStore().save(target, content, mimeType);
    return ExportOutcome.downloaded;
  }

  /// Avisa (em linguagem simples) dos produtos que não cabem no ficheiro,
  /// ex.: caixas lidas só pelo código de barras, sem o NN de 7 dígitos.
  /// Devolve false se a pessoa preferir não guardar.
  Future<bool> _confirmSkippedProducts(
    FileProfile profile, {
    bool onlyCnp = false,
  }) async {
    final skipped = await widget.exporter.fixedWidthSkipped(
      widget.session.id,
      profile,
      onlyCnp: onlyCnp,
    );
    if (skipped.isEmpty || !mounted) {
      return true;
    }
    String nameOf(String code) => _askNameFor(
      code,
      _items.where((item) => item.productCode == code).firstOrNull?.codeType ??
          '',
    );
    final names = [for (final code in skipped.take(5)) nameOf(code)];
    final count = skipped.length;
    final links = widget.exporter.cnpLinks;
    final canWrite = links != null && (onlyCnp || profile.codeDigits == 7);
    final result = await showDialog<_SkippedChoice>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        Widget button(
          String label,
          _SkippedChoice choice, {
          bool main = false,
        }) {
          void onPressed() => Navigator.of(context).pop(choice);
          final style = (main
              ? FilledButton.styleFrom
              : OutlinedButton.styleFrom)(minimumSize: const Size(0, 50));
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: main
                ? FilledButton(
                    style: style,
                    onPressed: onPressed,
                    child: Text(label),
                  )
                : OutlinedButton(
                    style: style,
                    onPressed: onPressed,
                    child: Text(label),
                  ),
          );
        }

        return AlertDialog(
          title: Text(
            canWrite
                ? (count == 1 ? 'Falta 1 CNP' : 'Faltam $count CNP')
                : (count == 1
                      ? '1 produto fica de fora'
                      : '$count produtos ficam de fora'),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                canWrite
                    ? 'Sem CNP não entram no ficheiro.'
                    : 'Não têm o código de ${profile.codeDigits} dígitos '
                          '(o NN da caixa). Normalmente são caixas lidas só '
                          'pelo código de barras.',
              ),
              const SizedBox(height: 10),
              for (final name in names.take(3))
                Text('• $name', style: theme.textTheme.bodySmall),
              if (count > 3)
                Text('• e mais ${count - 3}', style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              if (canWrite) ...[
                button('Escrever os CNP', _SkippedChoice.writeCnp, main: true),
                button(
                  count == 1 ? 'Exportar sem ele' : 'Exportar sem eles',
                  _SkippedChoice.saveAnyway,
                ),
              ] else
                button(
                  'Guardar na mesma',
                  _SkippedChoice.saveAnyway,
                  main: true,
                ),
              button('Cancelar', _SkippedChoice.cancel),
            ],
          ),
        );
      },
    );
    switch (result) {
      case _SkippedChoice.saveAnyway:
        return true;
      case _SkippedChoice.writeCnp:
        if (!mounted || links == null) return false;
        final events = await widget.repository.listEventsForSession(
          widget.session.id,
        );
        if (!mounted) return false;
        final products = MissingCnpProduct.fromEvents(
          productCodes: skipped,
          events: events,
          quantities: {for (final item in _items) item.productCode: item.qty},
          nameOf: (code) {
            final name = nameOf(code);
            return name.startsWith('EAN ') ? null : name;
          },
        );
        final exit = await showMissingCnpPage(
          context,
          products: products,
          links: links,
          canExport: true,
        );
        // "Exportar" no fim do ecrã: segue (os que faltarem ficam de fora,
        // como o botão diz). Voltar atrás não exporta.
        return mounted && exit == MissingCnpExit.export;
      case _SkippedChoice.cancel:
      case null:
        return false;
    }
  }

  ExportFormat _mapExportPreference(ExportPreference preference) {
    switch (preference) {
      case ExportPreference.csv:
        return ExportFormat.csv;
      case ExportPreference.json:
        return ExportFormat.json;
      case ExportPreference.txt:
        return ExportFormat.txt;
      case ExportPreference.sifarma:
        return ExportFormat.sifarma;
    }
  }

  ExportPreference _mapExportFormat(ExportFormat format) {
    switch (format) {
      case ExportFormat.csv:
        return ExportPreference.csv;
      case ExportFormat.json:
        return ExportPreference.json;
      case ExportFormat.txt:
        return ExportPreference.txt;
      case ExportFormat.sifarma:
        return ExportPreference.sifarma;
    }
  }

  Widget _buildFeedbackPanel() {
    return const SizedBox.shrink();
  }

  Widget _buildScannerDebugOverlay() {
    return const SizedBox.shrink();
  }

  // ---------------------------------------------------------------------------
  // Leitura contínua de vários códigos.
  //
  // Cada imagem da câmara passa pelo [ScanTracker], que segue todos os
  // códigos visíveis. Quando um código fica estável:
  // - Data Matrix: regista logo (o número de série evita contar a mesma
  //   embalagem duas vezes);
  // - código de barras: espera um instante para juntar caixas iguais que
  //   estejam lado a lado; se houver mais de uma, ou se o produto já tinha
  //   sido contado, pergunta quantas embalagens são.
  // ---------------------------------------------------------------------------

  void _onCapture(BarcodeCapture capture, Size previewSize) {
    if (!mounted || _isPaused || _pausedByLifecycle || !_scannerOpen) {
      return;
    }
    _lastPreviewSize = previewSize;
    final texture = capture.size == Size.zero
        ? (_cameraController?.value.size ?? Size.zero)
        : capture.size;
    final detections = <CodeDetection>[];
    for (final barcode in capture.barcodes) {
      final raw = _canonicalRaw(barcode.rawValue);
      if (raw == null || !barcode.inScanWindow) {
        continue;
      }
      final quad = barcode.corners.length >= 4 && texture != Size.zero
          ? mapCornersToPreview(barcode.corners, texture, previewSize)
          : _fallbackQuad(previewSize);
      detections.add(
        CodeDetection(
          raw: raw,
          format: MobileScannerEngine.formatHint(barcode.format),
          quad: quad,
        ),
      );
    }
    final now = DateTime.now();
    for (final detection in detections) {
      if (!detection.isDataMatrix) continue;
      final normalized = normalizeScan(detection.raw);
      if (normalized.codeType == CodeType.gtin) {
        _dataMatrixSeenAt[normalized.productCode] = now;
        if (cnpFromGs1(detection.raw) == null) {
          _noCnpSeenAt[normalized.productCode] = now;
        }
      }
    }
    final ready = _tracker.update(detections, now);
    _publishScannerHeadline();
    if (_isRegistering) {
      // Pergunta aberta (CNP, quantidade): não aceita leituras novas. Ficam
      // por tratar e seguem quando a pergunta fechar, se ainda à vista.
      for (final track in ready) {
        track.handled = false;
      }
      return;
    }
    if (ready.isNotEmpty && (_settings?.value.saveReadPhotos ?? false)) {
      // Modo de verificação: a foto é tirada já, enquanto a caixa está à
      // vista; guarda-se quando a leitura ficar registada.
      final jpeg = takeScannerSnapshot();
      final visible = [for (final t in _tracker.tracks) t.raw];
      for (final track in ready) {
        _pendingSnapshots[track.raw] = (
          jpeg: jpeg,
          seenWith: _describeCodes(
            visible.where((raw) => raw != track.raw).toSet(),
          ),
        );
      }
    }
    // Vários códigos sem CNP na mesma imagem: "1 de 2", "2 de 2".
    final needCnp = [
      for (final track in ready)
        if (_needsCnpQuick(track.raw)) track.raw,
    ];
    if (needCnp.length > 1) {
      for (var i = 0; i < needCnp.length; i++) {
        _cnpProgress[needCnp[i]] = '${i + 1} de ${needCnp.length}';
      }
    }
    for (final track in ready) {
      if (track.isDataMatrix && _hasSerial(track.raw)) {
        _enqueueScanJob(() => _registerDataMatrix(track));
      } else {
        // Código de barras, ou DataMatrix sem número de série (ex.:
        // dispositivos médicos): não distingue caixas iguais, por isso
        // pergunta quantas são, como no código de barras.
        _pendingLinear.add(track);
        _linearSettleTimer ??= Timer(_linearSettleDelay, _flushPendingLinear);
      }
    }
  }

  /// Mesmo conteúdo, mesma forma, venha de que leitor vier: sem prefixo de
  /// simbologia (]d2, ]C1, ...), sem separador GS inicial nem espaços.
  static String? _canonicalRaw(String? raw) {
    if (raw == null) return null;
    var value = raw.trim();
    if (value.length > 3 && value.startsWith(']')) value = value.substring(3);
    while (value.startsWith('')) {
      value = value.substring(1);
    }
    return value.isEmpty ? null : value;
  }

  List<Offset> _fallbackQuad(Size previewSize) {
    final rect = Rect.fromCenter(
      center: previewSize.center(Offset.zero),
      width: previewSize.width * 0.5,
      height: previewSize.width * 0.2,
    );
    return [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft];
  }

  void _publishScannerHeadline() {
    if (_isRegistering) {
      return;
    }
    final visible = _tracker.tracks.length;
    if (visible == 0) {
      if (_scannerVisualState == ScannerVisualState.detected) {
        _setScannerVisualState(
          ScannerVisualState.searching,
          title: 'A procurar',
          feedback: '',
        );
      }
      return;
    }
    _setScannerVisualState(
      ScannerVisualState.detected,
      title: visible == 1 ? '1 código à vista' : '$visible códigos à vista',
      feedback: '',
    );
  }

  void _enqueueScanJob(Future<void> Function() job) {
    _scanJobs = _scanJobs.then((_) async {
      if (!mounted || !_scannerOpen) {
        return;
      }
      try {
        await job();
      } catch (error) {
        _scannerLog('scan_job_failed $error');
      }
    });
  }

  void _flushPendingLinear() {
    _linearSettleTimer = null;
    final pending = List.of(_pendingLinear);
    _pendingLinear.clear();
    final byRaw = <String, List<TrackedCode>>{};
    for (final track in pending) {
      byRaw.putIfAbsent(track.raw, () => []).add(track);
    }
    for (final entry in byRaw.entries) {
      _enqueueScanJob(() => _registerLinear(entry.key, entry.value));
    }
  }

  int _quantityFor(String productCode, String codeType) => _items
      .where(
        (item) => item.productCode == productCode && item.codeType == codeType,
      )
      .fold<int>(0, (total, item) => total + item.qty);

  String _displayNameFor(String productCode, String codeType) =>
      _resolutionForCode(
        productCode,
        codeType,
      )?.medication?.entry.displayName ??
      productCode;

  /// Nome para as perguntas: sem nome no catálogo, o código como vem na
  /// caixa ("EAN 5601234567892"), em vez do GTIN-14 guardado.
  String _askNameFor(String productCode, String codeType) {
    final name = _displayNameFor(productCode, codeType);
    if (name != productCode) return name;
    final cnp =
        widget.exporter.cnpLinks?.cnpFor(productCode) ??
        widget.exporter.cnpByProductFrom(_events)[productCode];
    if (cnp != null && cnp != productCode) return 'CNP $cnp';
    final ean = InventoryExporter.gtinForDisplay(productCode);
    return ean == null ? productCode : 'EAN $ean';
  }

  Future<void> _registerDataMatrix(TrackedCode track) async {
    // Sem CNP (ex.: DataMatrix estrangeiro) pergunta-o antes de contar.
    final product = await widget.repository.resolveProduct(
      sessionId: widget.session.id,
      raw: track.raw,
      formatHint: track.format,
    );
    if (!mounted || !await _ensureCnp(product, [track], raw: track.raw)) {
      return;
    }
    final outcome = await widget.repository.registerScan(
      sessionId: widget.session.id,
      raw: track.raw,
      formatHint: track.format,
    );
    if (!mounted) {
      return;
    }
    if (outcome.wasDuplicateSerial) {
      _tracker.setStatus([track], TrackedCodeStatus.alreadyCounted);
      _setScannerVisualState(
        ScannerVisualState.error,
        title: 'Embalagem já contada',
        feedback: 'O mesmo número de série já foi lido neste inventário.',
        keepFor: const Duration(milliseconds: 1400),
      );
      await _readFeedback(success: false);
      return;
    }
    final event = outcome.event;
    if (event == null) {
      _tracker.setStatus([track], TrackedCodeStatus.rejected);
      await _readFeedback(success: false);
      return;
    }
    unawaited(_learnCnp([event]));
    unawaited(_saveSnapshotFor(track.raw, event));
    if (outcome.relinked > 0) {
      // Caixas deste NN já lidas pelo código de barras juntaram-se a este
      // produto: a lista volta a vir da base de dados.
      await Future.wait([_loadItems(), _loadEvents()]);
      if (!mounted) {
        return;
      }
    } else {
      _applyAcceptedScans([event]);
    }
    await _resolveSameBoxAsBarcode(event, track);
    if (!mounted) {
      return;
    }
    _boxDoneAt[event.productCode] = DateTime.now();
    if (!_productHasCnp(event.productCode)) {
      _noCnpSeenAt[event.productCode] = DateTime.now();
    }
    final total = _quantityFor(event.productCode, event.codeType);
    _tracker.setStatus(
      [track],
      TrackedCodeStatus.counted,
      badge: 'total $total',
    );
    _announceRead(event, added: 1, total: total);
    await _readFeedback(success: true);
  }

  Future<void> _registerLinear(String raw, List<TrackedCode> tracks) async {
    final format = tracks.first.format;
    var normalized = await widget.repository.resolveProduct(
      sessionId: widget.session.id,
      raw: raw,
      formatHint: format,
    );
    if (!mounted) {
      return;
    }
    if (_sevenDigits.hasMatch(raw)) {
      // Código "CNP" de um produto já ligado a esse CNP: conta nesse produto.
      final all = widget.exporter.cnpLinks?.all ?? const <String, String>{};
      final linked = _items
          .where((item) => all[item.productCode] == raw)
          .firstOrNull;
      if (linked != null) {
        normalized = NormalizedScan(
          productCode: linked.productCode,
          codeType: linked.codeType,
        );
      }
    }
    if (_sevenDigits.hasMatch(raw) &&
        CnpLinks.isValidCnp(raw) &&
        normalized.codeType != CodeType.gtin &&
        _noCnpBoxSeenRecently()) {
      // Código "CNP" de uma caixa sem CNP acabada de ler (DataMatrix ou
      // EAN): é a mesma caixa. Não conta nem cria outro produto.
      _markSameBox(tracks, 'mesma caixa');
      return;
    }
    if (_sevenDigits.hasMatch(raw) &&
        normalized.productCode != raw &&
        _boxDoneRecently(normalized.productCode)) {
      // Código "CNP" de uma caixa acabada de tratar pelo outro código.
      _markSameBox(tracks, 'mesma caixa');
      return;
    }
    if (!isGs1DataMatrixRaw(raw) &&
        _dataMatrixSeenRecently(normalized.productCode)) {
      // Código de barras e DataMatrix (ou o "CNP") da mesma caixa: já
      // contou. Não soma nem pergunta.
      _markSameBox(tracks, 'mesma caixa');
      return;
    }
    if (!await _ensureCnp(normalized, tracks, raw: raw)) {
      return;
    }
    if ((normalized.codeType == CodeType.gtin ||
            normalized.codeType == CodeType.ean) &&
        !_productHasCnp(normalized.productCode)) {
      _noCnpSeenAt[normalized.productCode] = DateTime.now();
    }
    final existing = _quantityFor(normalized.productCode, normalized.codeType);
    var additions = tracks.length;
    // Código de barras não distingue caixas iguais: pergunta-se sempre
    // quantas são (o DataMatrix é que conta sozinho, caixa a caixa).
    const ask = true;
    if (ask) {
      _tracker.setStatus(tracks, TrackedCodeStatus.needsQuantity);
      _isRegistering = true;
      int? toAdd;
      try {
        final cnp =
            widget.exporter.cnpByProductFrom(_events)[normalized.productCode] ??
            widget.exporter.cnpLinks?.cnpFor(normalized.productCode) ??
            (CnpLinks.isValidCnp(normalized.productCode)
                ? normalized.productCode
                : null);
        toAdd = await _askBarcodeQuantity(
          name: _askNameFor(normalized.productCode, normalized.codeType),
          cnp: cnp,
          note: isGs1DataMatrixRaw(raw) ? 'DataMatrix sem n.º de série.' : null,
          code: raw,
          alreadyCounted: existing,
          inView: tracks.length,
        );
      } finally {
        _isRegistering = false;
      }
      if (!mounted) {
        return;
      }
      if (toAdd == null || toAdd <= 0) {
        _boxDoneAt[normalized.productCode] = DateTime.now();
        _tracker.setStatus(
          tracks,
          TrackedCodeStatus.alreadyCounted,
          badge: 'total $existing',
        );
        _setScannerVisualState(
          ScannerVisualState.searching,
          title: 'A procurar',
          feedback: 'Nada alterado',
        );
        return;
      }
      additions = toAdd.clamp(1, 999);
    }
    final events = <ScanEvent>[];
    for (var index = 0; index < additions; index += 1) {
      final outcome = await widget.repository.registerScan(
        sessionId: widget.session.id,
        raw: raw,
        formatHint: format,
      );
      final event = outcome.event;
      if (event != null) {
        events.add(event);
      }
    }
    if (!mounted) {
      return;
    }
    if (events.isEmpty) {
      _tracker.setStatus(tracks, TrackedCodeStatus.rejected);
      _setScannerVisualState(
        ScannerVisualState.error,
        title: 'Código não reconhecido',
        feedback: 'A leitura não produziu um registo válido.',
        keepFor: const Duration(seconds: 2),
      );
      await _readFeedback(success: false);
      return;
    }
    unawaited(_saveSnapshotFor(raw, events.first));
    if (isGs1DataMatrixRaw(raw)) unawaited(_learnCnp(events));
    _applyAcceptedScans(events);
    // O prazo do código "CNP" desta caixa conta a partir de agora (depois
    // da pergunta da quantidade).
    _boxDoneAt[events.first.productCode] = DateTime.now();
    if (!_sevenDigits.hasMatch(raw) &&
        !_productHasCnp(events.first.productCode)) {
      _noCnpSeenAt[events.first.productCode] = DateTime.now();
    }
    final total = existing + events.length;
    _tracker.setStatus(
      tracks,
      TrackedCodeStatus.counted,
      badge: events.length > 1
          ? '+${events.length} · total $total'
          : 'total $total',
    );
    _announceRead(events.last, added: events.length, total: total);
    await _readFeedback(success: true);
  }

  Future<void> _saveSnapshotFor(String raw, ScanEvent event) async {
    final snapshot = _pendingSnapshots.remove(raw);
    if (snapshot == null) return;
    try {
      await widget.repository.saveSnapshot(
        eventId: event.id,
        sessionId: event.sessionId,
        jpeg: await snapshot.jpeg,
        seenWith: snapshot.seenWith,
      );
    } catch (error) {
      _scannerLog('snapshot_failed $error');
    }
  }

  /// "EAN 7613035318809 · DataMatrix NN 3761988" para os códigos à vista.
  static String _describeCodes(Iterable<String> raws) {
    return raws
        .map((raw) {
          final cnp = cnpFromGs1(raw);
          final normalized = normalizeScan(raw);
          if (normalized.codeType == CodeType.gtin && raw.length > 14) {
            return cnp != null
                ? 'DataMatrix NN $cnp'
                : 'DataMatrix ${InventoryExporter.gtinForDisplay(normalized.productCode) ?? normalized.productCode}';
          }
          final shown =
              InventoryExporter.gtinForDisplay(normalized.productCode) ??
              normalized.productCode;
          return CnpLinks.isValidCnp(shown) ? 'NN $shown' : 'EAN $shown';
        })
        .join(' · ');
  }

  /// DataMatrix com GTIN e NN (AI 714): fica a saber o CNP desse GTIN, para
  /// o código de barras EAN da mesma caixa não voltar a pedir.
  Future<void> _learnCnp(Iterable<ScanEvent> events) async {
    final links = widget.exporter.cnpLinks;
    if (links == null) return;
    for (final event in events) {
      final cnp = cnpFromGs1(event.raw);
      if (cnp != null && event.codeType == CodeType.gtin) {
        await links.link(event.productCode, cnp);
      }
    }
  }

  /// Sem CNP o produto não conta (não entraria no ficheiro do Sifarma).
  /// Se faltar, pergunta-o logo; "Não contar" (ou fechar) devolve false.
  Future<bool> _ensureCnp(
    NormalizedScan product,
    List<TrackedCode> tracks, {
    String? raw,
  }) async {
    final links = widget.exporter.cnpLinks;
    final code = product.productCode;
    if (links == null ||
        CnpLinks.isValidCnp(code) ||
        links.cnpFor(code) != null ||
        (raw != null && cnpFromGs1(raw) != null) ||
        _productHasCnp(code)) {
      return true;
    }
    _tracker.setStatus(tracks, TrackedCodeStatus.needsQuantity, badge: 'CNP?');
    _isRegistering = true;
    final dataMatrix =
        tracks.where((t) => t.isDataMatrix).map((t) => t.raw).firstOrNull ??
        (raw != null && isGs1DataMatrixRaw(raw) ? raw : null);
    // Foto da câmara só em memória (mesmo com "Guardar foto" desligado),
    // com o código em causa marcado, para saber de que caixa se trata.
    final photo = takeScannerSnapshot();
    final preview = _lastPreviewSize;
    Rect? highlight;
    final quad = tracks.firstOrNull?.quad;
    if (quad != null && quad.isNotEmpty && !preview.isEmpty) {
      final xs = quad.map((p) => p.dx);
      final ys = quad.map((p) => p.dy);
      highlight = Rect.fromLTRB(
        xs.reduce(min) / preview.width,
        ys.reduce(min) / preview.height,
        xs.reduce(max) / preview.width,
        ys.reduce(max) / preview.height,
      );
    }
    final progress = raw == null ? null : _cnpProgress.remove(raw);
    String? cnp;
    try {
      cnp = await askCnp(
        context,
        name: _askNameFor(code, product.codeType),
        productCode: code,
        progress: progress,
        photo: photo,
        highlight: highlight,
        foreignCountry: dataMatrix == null
            ? null
            : foreignNhrnCountry(dataMatrix),
        counting: true,
      );
    } finally {
      _isRegistering = false;
    }
    if (!mounted) return false;
    if (cnp == null) {
      // O código "CNP" desta caixa, se for lido a seguir, também não conta.
      _noCnpSeenAt[code] = DateTime.now();
      _rejectNoCnp(tracks);
      return false;
    }
    _boxDoneAt[code] = DateTime.now();
    await links.link(code, cnp);
    // Ler a seguir o código "CNP" desta caixa não conta outra caixa.
    _dataMatrixSeenAt[code] = DateTime.now();
    return true;
  }

  /// "Não contar" na pergunta do CNP: a moldura fica discreta (o aviso já
  /// estava na pergunta) e o leitor volta a procurar.
  void _rejectNoCnp(List<TrackedCode> tracks) {
    _tracker.setStatus(tracks, TrackedCodeStatus.skipped);
    _setScannerVisualState(
      ScannerVisualState.searching,
      title: 'A procurar',
      feedback: '',
    );
  }

  void _markSameBox(List<TrackedCode> tracks, String badge) {
    _tracker.setStatus(tracks, TrackedCodeStatus.alreadyCounted, badge: badge);
    _setScannerVisualState(
      ScannerVisualState.searching,
      title: 'Mesma caixa',
      feedback: 'Não conta outra vez',
      keepFor: const Duration(milliseconds: 1400),
    );
  }

  /// DataMatrix de um produto que já tem caixas contadas pelo código de
  /// barras: pode ser uma dessas caixas. Se a pessoa disser que é a mesma,
  /// a leitura do código de barras dá lugar à do DataMatrix (o total não
  /// muda e ganha lote e validade); senão, é mais uma caixa.
  Future<void> _resolveSameBoxAsBarcode(
    ScanEvent event,
    TrackedCode track,
  ) async {
    final events = await widget.repository.listEventsForProduct(
      widget.session.id,
      event.productCode,
    );
    final byBarcode = [
      for (final e in events)
        if (!e.isDeleted && e.id != event.id && !isGs1DataMatrixRaw(e.raw)) e,
    ];
    if (byBarcode.isEmpty || !mounted) return;
    _tracker.setStatus(
      [track],
      TrackedCodeStatus.needsQuantity,
      badge: 'Mesma caixa?',
    );
    _isRegistering = true;
    bool? same;
    try {
      same = await showAppBottomSheet<bool>(
        context: context,
        backgroundColor: Theme.of(context).cardColor,
        isScrollControlled: true,
        builder: (context) => _SameBoxSheet(
          name: _askNameFor(event.productCode, event.codeType),
          byBarcode: byBarcode.length,
        ),
      );
    } finally {
      _isRegistering = false;
    }
    if (same != true || !mounted) return;
    byBarcode.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await widget.repository.deleteEvent(byBarcode.first.id);
    await _reloadInventoryData();
  }

  void _announceRead(
    ScanEvent event, {
    required int added,
    required int total,
  }) {
    final name = _askNameFor(event.productCode, event.codeType);
    _setScannerVisualState(
      ScannerVisualState.read,
      title: added > 1 ? '+$added · $name' : name,
      feedback: 'Total: $total',
      keepFor: const Duration(milliseconds: 1400),
    );
    unawaited(_refreshResolutions(triggerBackground: true));
  }

  Future<void> _readFeedback({required bool success}) async {
    final settings = _settings?.value;
    if (settings?.vibrateOnRead ?? false) {
      if (success) {
        unawaited(HapticFeedback.lightImpact());
      } else {
        unawaited(HapticFeedback.heavyImpact());
      }
    }
    if (settings?.soundOnRead ?? true) {
      await (success
          ? _soundPlayer.playScanAccepted()
          : _soundPlayer.playScanError());
    }
  }

  Future<int?> _askBarcodeQuantity({
    required String name,
    String? cnp,
    String? note,
    required String code,
    required int alreadyCounted,
    required int inView,
  }) {
    return showAppBottomSheet<int>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _BarcodeQuantitySheet(
        name: name,
        cnp: cnp,
        note: note,
        code: code,
        alreadyCounted: alreadyCounted,
        inView: inView,
      ),
    );
  }

  void _publishScannerOverlay() {
    final next = _ScannerOverlayViewState(
      visualState: _scannerVisualState,
      title: _scannerStatusTitle,
      modeHint: _modeHelperLabel,
      feedbackText: _scannerFeedbackText,
    );
    if (_scannerOverlay.value == next) {
      return;
    }
    _scannerOverlay.value = next;
  }

  // ignore: unused_element
  double _cameraPreviewHeight(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return (width * 0.64).clamp(208.0, 268.0);
  }

  Widget _buildCameraPreview() {
    final mobileEngine = _engine is MobileScannerEngine
        ? _engine as MobileScannerEngine
        : null;
    if (!_scannerOpen || mobileEngine == null || _cameraController == null) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final layoutSize = Size(constraints.maxWidth, constraints.maxHeight);
        // Lê tudo o que se vê na pré-visualização (vários códigos de uma vez).
        final scanWindow = Offset.zero & layoutSize;
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.zero,
              child: kIsWeb
                  ? _WebCameraFeed(
                      controller: _cameraController!,
                      onCapture: (capture) => _onCapture(capture, layoutSize),
                      describeError: _describeScannerError,
                    )
                  : MobileScanner(
                      controller: _cameraController!,
                      onDetect: (capture) => _onCapture(capture, layoutSize),
                      scanWindow: scanWindow,
                      errorBuilder: (context, error, child) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Text(
                              _describeScannerError(error),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (!overlayDrawnByBrowser)
              ClipRRect(
                borderRadius: BorderRadius.zero,
                child: ScanOverlay(tracker: _tracker),
              ),
            _buildScannerDebugOverlay(),
          ],
        );
      },
    );
  }

  Widget _buildSummaryStrip() {
    return TourTargetAnchor(
      targetId: AppTourTargetId.inventorySummaryStrip,
      child: Row(
        children: [
          Expanded(
            child: _SummaryMetric(label: 'ITENS', value: '${_items.length}'),
          ),
          Expanded(
            child: _SummaryMetric(label: 'QTD', value: '$_totalReads'),
          ),
          Expanded(
            child: _SummaryMetric(label: 'ÚLTIMO', value: _latestReadLabel),
          ),
        ],
      ),
    );
  }

  Widget _buildModeTabs() {
    return TourTargetAnchor(
      targetId: AppTourTargetId.inventoryModeTabs,
      child: Row(
        children: [
          _PillTab(
            label: 'Produtos',
            selected: _activeTab == InventoryTab.products,
            onTap: () => setState(() => _activeTab = InventoryTab.products),
          ),
          const SizedBox(width: 8),
          _PillTab(
            label: 'Leituras',
            selected: _activeTab == InventoryTab.recentReads,
            onTap: () => setState(() => _activeTab = InventoryTab.recentReads),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChips() {
    return TourTargetAnchor(
      targetId: AppTourTargetId.inventoryFilterChips,
      child: Row(
        children: [
          _FilterChip(
            label: 'Todos',
            selected: _activeFilter == InventoryQuickFilter.all,
            onTap: () =>
                setState(() => _activeFilter = InventoryQuickFilter.all),
          ),
          const SizedBox(width: 10),
          _FilterChip(
            label: 'A expirar',
            selected: _activeFilter == InventoryQuickFilter.expiring,
            warning: true,
            onTap: () =>
                setState(() => _activeFilter = InventoryQuickFilter.expiring),
          ),
          const SizedBox(width: 10),
          _FilterChip(
            label: 'Sem catálogo',
            selected: _activeFilter == InventoryQuickFilter.unresolved,
            onTap: () =>
                setState(() => _activeFilter = InventoryQuickFilter.unresolved),
          ),
        ],
      ),
    );
  }

  Widget _buildProductsTab() {
    final items = _filteredItems;
    if (items.isEmpty) {
      return TourTargetAnchor(
        targetId: AppTourTargetId.inventoryProductsList,
        child: _EmptyState(
          query: _searchController.text,
          onClearQuery: _clearSearch,
        ),
      );
    }
    final statsByCode = _eventStatsByCode;
    return Column(
      children: [
        for (var i = 0; i < items.length; i++)
          _buildProductTile(items[i], statsByCode, first: i == 0),
      ],
    );
  }

  /// Lista de produtos que só constrói os cartões que estão no ecrã
  /// (fluida mesmo com centenas de produtos).
  Widget _buildProductsSliver({bool withMissingCnp = false}) {
    final items = _filteredItems;
    if (items.isEmpty) {
      return SliverToBoxAdapter(child: _buildProductsTab());
    }
    final statsByCode = _eventStatsByCode;
    final cnpByCode = widget.exporter.cnpByProductFrom(_events);
    final missing = {
      for (final item in _items)
        if (item.qty > 0 && cnpByCode[item.productCode] == null)
          item.productCode,
    };
    final list = SliverList.builder(
      itemCount: items.length,
      itemBuilder: (context, index) => _buildProductTile(
        items[index],
        statsByCode,
        first: index == 0,
        missingCnp: missing.contains(items[index].productCode),
        cnp: cnpByCode[items[index].productCode],
      ),
    );
    final links = widget.exporter.cnpLinks;
    if (!withMissingCnp || missing.isEmpty || links == null) return list;
    final products = MissingCnpProduct.fromEvents(
      productCodes: [
        for (final item in _items)
          if (missing.contains(item.productCode)) item.productCode,
      ],
      events: _events,
      quantities: {for (final item in _items) item.productCode: item.qty},
      nameOf: (code) {
        final item = _items.where((i) => i.productCode == code).firstOrNull;
        final name = _askNameFor(code, item?.codeType ?? '');
        return name.startsWith('EAN ') ? null : name;
      },
    );
    return SliverMainAxisGroup(
      slivers: [
        list,
        SliverToBoxAdapter(
          child: MissingCnpList(
            products: products,
            links: links,
            onSaved: () => setState(() {}),
          ),
        ),
      ],
    );
  }

  Widget _buildProductTile(
    InventoryItem item,
    Map<String, _EventSummary> statsByCode, {
    required bool first,
    bool missingCnp = false,
    String? cnp,
  }) {
    final fresh =
        DateTime.now().difference(item.lastScanAt) < const Duration(seconds: 2);
    final tile = Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: FreshHighlight(
        key: ValueKey('${item.id}-${item.qty}'),
        active: fresh,
        child: Pressable(
          scale: 0.98,
          child: RepaintBoundary(
            child: _ProductCard(
              item: item,
              summary: statsByCode[item.productCode],
              resolution: _resolutionForCode(item.productCode, item.codeType),
              missingCnp: missingCnp,
              cnp: cnp,
              onTap: () async {
                if (_scannerOpen) {
                  await _closeScanner();
                }
                if (!mounted) {
                  return;
                }
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProductDetailPage(
                      repository: widget.repository,
                      enrichmentService: widget.enrichmentService,
                      session: widget.session,
                      item: item,
                      cnpLinks: widget.exporter.cnpLinks,
                    ),
                  ),
                );
                await _reloadInventoryData();
              },
            ),
          ),
        ),
      ),
    );
    return first
        ? TourTargetAnchor(
            targetId: AppTourTargetId.inventoryProductsList,
            child: tile,
          )
        : tile;
  }

  Widget _buildRecentReadsTab() {
    final events = _filteredEvents;
    if (events.isEmpty) {
      return _EmptyState(
        query: _searchController.text,
        onClearQuery: _clearSearch,
      );
    }

    return Column(
      children: events.map((event) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _ReadCard(
            event: event,
            resolution: _resolutionForCode(event.productCode, event.codeType),
            onDelete: event.isDeleted ? null : () => _deleteEvent(event),
          ),
        );
      }).toList(),
    );
  }

  bool _isExpiring(DateTime? expiry) {
    if (expiry == null) {
      return false;
    }
    final alertDays = _settings?.value.expiryAlertDays ?? 30;
    final today = DateTime.now();
    final expiryDay = DateTime(expiry.year, expiry.month, expiry.day);
    final startOfToday = DateTime(today.year, today.month, today.day);
    return expiryDay.difference(startOfToday).inDays <= alertDays;
  }

  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
      if (!_isSearching) {
        _clearSearch();
      }
    });
  }

  void _clearSearch() {
    _searchController.clear();
  }

  @override
  Widget build(BuildContext context) {
    _tourController?.markPageVisible(AppTourPage.inventory);
    // "Voltar" com o leitor aberto fecha só o leitor; sem leitor, volta à
    // lista de inventários (um passo de cada vez).
    return PopScope(
      canPop: !_scannerOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _scannerOpen) {
          unawaited(_closeScanner());
        }
      },
      child: Scaffold(
        body: AnimatedSwitcher(
          // Sem cruzamento entre ecrãs: o movimento é a câmara a deslizar.
          duration: Duration.zero,
          child: _scannerOpen
              ? KeyedSubtree(
                  key: const ValueKey('scanner'),
                  child: _buildScannerDrawerBody(),
                )
              : KeyedSubtree(
                  key: const ValueKey('list'),
                  child: _buildInventoryList(),
                ),
        ),
        floatingActionButton: _scannerOpen
            ? null
            : TourTargetAnchor(
                targetId: AppTourTargetId.inventoryScannerFab,
                child: Pressable(
                  child: FloatingActionButton.extended(
                    onPressed: _toggleScanner,
                    icon: const Icon(Icons.center_focus_strong),
                    label: const Text('Abrir leitor'),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildInventoryList({ScrollController? controller}) {
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: () async {
          await _reloadInventoryData();
        },
        child: CustomScrollView(
          controller: controller,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                context.s(18),
                context.s(14),
                context.s(18),
                0,
              ),
              sliver: SliverList.list(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const Spacer(),
                      const TourHelpButton(topic: AppTourTopic.inventory),
                      TourTargetAnchor(
                        targetId: AppTourTargetId.inventorySearchButton,
                        child: SizedBox.square(
                          dimension: context.s(48),
                          child: IconButton(
                            tooltip: context.tr('Pesquisar'),
                            onPressed: _toggleSearch,
                            icon: Icon(
                              _isSearching ? Icons.close : Icons.search,
                            ),
                          ),
                        ),
                      ),
                      TourTargetAnchor(
                        targetId: AppTourTargetId.inventoryExportButton,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: context.s(4),
                          ),
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              padding: EdgeInsets.symmetric(
                                horizontal: context.s(12),
                              ),
                            ),
                            onPressed: _isExporting ? null : _openExportFlow,
                            icon: const Icon(Icons.ios_share_rounded, size: 18),
                            label: const Text('Exportar', maxLines: 1),
                          ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'session_settings') {
                            _openSessionSettingsSheet();
                          } else if (value == 'delete_session') {
                            _confirmDeleteSession();
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(
                            value: 'session_settings',
                            child: Text('Definições do inventário'),
                          ),
                          PopupMenuItem(
                            value: 'delete_session',
                            child: Text('Apagar inventário'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Padding(
                    padding: EdgeInsets.only(left: context.s(6)),
                    child: _isSearching
                        ? TextField(
                            controller: _searchController,
                            autofocus: true,
                            decoration: InputDecoration(
                              hintText: context.tr('Filtrar produtos...'),
                              prefixIcon: Icon(Icons.search),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              MarqueeText(
                                widget.session.name,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              SizedBox(height: context.s(3)),
                              Text(
                                'A contar...',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ),
                  ),
                  SizedBox(height: context.s(12)),
                  _buildFeedbackPanel(),
                  SizedBox(height: context.s(14)),
                  _buildSummaryStrip(),
                  SizedBox(height: context.s(16)),
                  _buildFilterChips(),
                  SizedBox(height: context.s(14)),
                  _buildModeTabs(),
                  SizedBox(height: context.s(18)),
                  if (_activeTab != InventoryTab.products)
                    _buildRecentReadsTab(),
                ],
              ),
            ),
            if (_activeTab == InventoryTab.products)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: context.s(18)),
                sliver: _buildProductsSliver(withMissingCnp: true),
              ),
            SliverToBoxAdapter(child: SizedBox(height: context.s(132))),
          ],
        ),
      ),
    );
  }

  /// Parte do ecrã ocupada pela câmara no modo leitor.
  static const double _cameraFraction = 0.4;

  int get _totalBoxes => _items.fold<int>(0, (total, item) => total + item.qty);

  /// Painel por baixo da câmara: inventário, última leitura (com "Anular") e,
  /// ao puxar para cima, os produtos já contados.
  Widget _buildScannerPanel(ScrollController? controller) {
    final theme = Theme.of(context);
    final last = _events.where((event) => !event.isDeleted).firstOrNull;
    final products = _items.length;
    return CustomScrollView(
      controller: controller,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            context.s(16),
            context.s(14),
            context.s(16),
            0,
          ),
          sliver: SliverList.list(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MarqueeText(
                          widget.session.name,
                          style: theme.textTheme.titleMedium,
                        ),
                        AnimatedCount(
                          '${products == 1 ? '1 produto' : '$products produtos'}'
                          ' · '
                          '${_totalBoxes == 1 ? '1 embalagem' : '$_totalBoxes embalagens'}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const TourHelpButton(topic: AppTourTopic.reader),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.inventoryScannerFab,
                    child: Pressable(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          backgroundColor: context.palette.surfaceMuted,
                          foregroundColor: Theme.of(
                            context,
                          ).colorScheme.onSurface,
                        ),
                        onPressed: _closeScanner,
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Fechar', maxLines: 1),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.s(12)),
              TourTargetAnchor(
                targetId: AppTourTargetId.inventoryScannerLastRead,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0.08, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  layoutBuilder: (current, previous) =>
                      Stack(children: [...previous, ?current]),
                  child: last == null
                      ? const _LastReadCard.empty(key: ValueKey('empty'))
                      : _LastReadCard(
                          key: ValueKey(last.id),
                          name: _askNameFor(last.productCode, last.codeType),
                          total: _quantityFor(last.productCode, last.codeType),
                          onUndo: () => _undoRead(last),
                        ),
                ),
              ),
              SizedBox(height: context.s(18)),
              Text('Produtos contados', style: theme.textTheme.labelLarge),
              SizedBox(height: context.s(8)),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            context.s(16),
            0,
            context.s(16),
            context.s(24),
          ),
          sliver: _buildProductsSliver(),
        ),
      ],
    );
  }

  /// Desfaz a última leitura sem perguntar (é o gesto de "engano").
  Future<void> _undoRead(ScanEvent event) async {
    final deleted = await widget.repository.deleteEvent(event.id);
    if (!deleted || !mounted) {
      return;
    }
    await _reloadInventoryData();
    _showSnack('Leitura anulada');
  }

  Widget _buildScannerDrawerBody() {
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cameraHeight = constraints.maxHeight * _cameraFraction;
          return Column(
            children: [
              TourTargetAnchor(
                targetId: AppTourTargetId.inventoryScannerCamera,
                child: AnimatedBuilder(
                  animation: _scannerReveal,
                  builder: (context, child) {
                    final t = Curves.easeOutCubic.transform(
                      _scannerReveal.value,
                    );
                    return ClipRect(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        heightFactor: t,
                        child: Opacity(opacity: t, child: child),
                      ),
                    );
                  },
                  child: SizedBox(
                    height: cameraHeight,
                    child: Padding(
                      padding: EdgeInsets.zero,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                            color: Colors.black,
                            child: _buildCameraPreview(),
                          ),
                          Positioned(
                            top: 8,
                            left: 8,
                            right: 8,
                            child: Row(
                              children: [
                                Expanded(
                                  child:
                                      ValueListenableBuilder<
                                        _ScannerOverlayViewState
                                      >(
                                        valueListenable: _scannerOverlay,
                                        builder: (context, overlay, child) {
                                          return _ScannerOverlay(
                                            visualState: overlay.visualState,
                                            title: overlay.title,
                                            feedback: overlay.feedbackText,
                                          );
                                        },
                                      ),
                                ),
                                const SizedBox(width: 8),
                                TourTargetAnchor(
                                  targetId: AppTourTargetId
                                      .inventoryScannerTorchButton,
                                  child: _TorchButton(
                                    controller: _cameraController,
                                    scannerOpen: _scannerOpen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(child: _buildScannerPanel(null)),
            ],
          );
        },
      ),
    );
  }
}

class ExportFlowPage extends StatefulWidget {
  const ExportFlowPage({
    super.key,
    required this.sessionName,
    required this.itemCount,
    required this.initialFormat,
    required this.initialMode,
    required this.initialTemplate,
    required this.buildPreview,
    required this.onSave,
    this.onShare,
    required this.onTemplateSaved,
    required this.onPreferredFormatChanged,
    this.sifarmaProfile = FileProfile.sifarma,
    this.onSifarmaProfileChanged,
    this.fileProfiles = FileProfile.defaultProfiles,
    this.selectedFileProfileId = 'qtd3-cod13',
    this.onFileProfileSaved,
    this.onFileProfileDeleted,
    this.onFileProfileSelected,
  });

  final FileProfile sifarmaProfile;
  final Future<void> Function(FileProfile profile)? onSifarmaProfileChanged;
  final List<FileProfile> fileProfiles;
  final String selectedFileProfileId;
  final Future<void> Function(FileProfile profile)? onFileProfileSaved;
  final Future<void> Function(String id)? onFileProfileDeleted;
  final Future<void> Function(String id)? onFileProfileSelected;
  final String sessionName;
  final int itemCount;
  final ExportFormat initialFormat;
  final ExportMode initialMode;
  final String initialTemplate;
  final Future<String> Function(
    ExportFormat format,
    ExportMode mode,
    String template,
  )
  buildPreview;
  final Future<ExportOutcome> Function(
    ExportFormat format,
    ExportMode mode,
    String template,
  )
  onSave;

  /// Enviar pela folha de partilha (onde o browser a tem).
  final Future<ExportOutcome> Function(
    ExportFormat format,
    ExportMode mode,
    String template,
  )?
  onShare;
  final Future<void> Function(String template) onTemplateSaved;
  final Future<void> Function(ExportFormat format) onPreferredFormatChanged;

  @override
  State<ExportFlowPage> createState() => _ExportFlowPageState();
}

class _ExportFlowPageState extends State<ExportFlowPage> {
  late ExportFormat _format;
  late ExportMode _mode;
  late TextEditingController _templateController;
  late List<FileProfile> _profiles;
  late FileProfile _sifarma;
  late String _profileId;
  String _preview = '...';
  bool _isLoading = true;

  static const _variables = [
    ('codigo', 'Código (CNP ou EAN)'),
    ('cnp', 'CNP'),
    ('gtin', 'GTIN/EAN'),
    ('name', 'Nome'),
    ('quantity', 'Qtd'),
    ('lot', 'Lote'),
    ('expiry', 'Validade'),
    ('session', 'Inventário'),
    ('date', 'Data'),
  ];

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat;
    _mode = widget.initialMode;
    _templateController = TextEditingController(text: widget.initialTemplate);
    _profiles = [...widget.fileProfiles];
    _sifarma = widget.sifarmaProfile;
    _profileId = widget.selectedFileProfileId;
    _templateController.addListener(_refreshPreview);
    _refreshPreview();
  }

  @override
  void dispose() {
    _templateController.removeListener(_refreshPreview);
    _templateController.dispose();
    super.dispose();
  }

  Future<void> _refreshPreview() async {
    setState(() {
      _isLoading = true;
    });
    final preview = await widget.buildPreview(
      _format,
      _mode,
      _templateController.text,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _preview = preview.isEmpty ? '...' : preview;
      _isLoading = false;
    });
  }

  /// Exportar: onde o telemóvel sabe partilhar, pergunta "Enviar" (Gmail,
  /// WhatsApp...) ou "Transferir" (fica nas Transferências). Senão transfere.
  Future<void> _chooseExport() async {
    if (widget.onShare == null || !canShareFiles()) {
      return _save();
    }
    final share = await showAppBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.s(12),
            0,
            context.s(12),
            context.s(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.send_outlined),
                title: const Text('Enviar'),
                subtitle: const Text('Gmail, WhatsApp, Drive…'),
                onTap: () => Navigator.of(context).pop(true),
              ),
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Transferir'),
                subtitle: const Text('Guardar nas Transferências do telemóvel'),
                onTap: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      ),
    );
    if (share == null || !mounted) return;
    await _save(share: share);
  }

  Future<void> _save({bool share = false}) async {
    await widget.onTemplateSaved(_templateController.text);
    await widget.onPreferredFormatChanged(_format);
    final action = share ? widget.onShare : widget.onSave;
    final outcome = await action!(_format, _mode, _templateController.text);
    if (!mounted) return;
    final message = switch (outcome) {
      ExportOutcome.downloaded =>
        kIsWeb ? 'Ficheiro guardado nas Transferências' : 'Ficheiro guardado',
      ExportOutcome.shared => 'Ficheiro enviado',
      ExportOutcome.cancelled => null,
    };
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _preview));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Copiado')));
    }
  }

  void _insertVariable(String variable) {
    final token = '{{$variable}}';
    final selection = _templateController.selection;
    final start = selection.start < 0
        ? _templateController.text.length
        : selection.start;
    final end = selection.end < 0
        ? _templateController.text.length
        : selection.end;
    final next = _templateController.text.replaceRange(start, end, token);
    _templateController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  Future<void> _setSifarma(FileProfile profile) async {
    setState(() => _sifarma = profile);
    await widget.onSifarmaProfileChanged?.call(profile);
    await _refreshPreview();
  }

  Future<void> _choose(
    ExportFormat format,
    ExportMode mode, {
    String? profileId,
  }) async {
    setState(() {
      _format = format;
      _mode = mode;
      if (profileId != null) _profileId = profileId;
    });
    if (profileId != null) {
      await widget.onFileProfileSelected?.call(profileId);
    }
    await _refreshPreview();
  }

  bool get _isSifarma =>
      _format == ExportFormat.sifarma && _mode == ExportMode.standard;

  Widget _destination({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    String? detail,
  }) {
    final palette = context.palette;
    return Padding(
      padding: EdgeInsets.only(bottom: context.s(8)),
      child: Pressable(
        scale: 0.98,
        child: Material(
          color: selected
              ? palette.accent.withValues(alpha: 0.16)
              : palette.surfaceMuted,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              constraints: const BoxConstraints(minHeight: 56),
              padding: EdgeInsets.symmetric(horizontal: context.s(14)),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected ? palette.accent : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: Row(
                children: [
                  Icon(icon, color: selected ? palette.accent : null),
                  SizedBox(width: context.s(12)),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      maxLines: 1,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  SizedBox(width: context.s(6)),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: selected ? 1 : 0,
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: palette.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Secção que abre e fecha, sem crescer com o conteúdo.
  Widget _accordion({
    required String title,
    required Widget child,
    bool initiallyExpanded = false,
    String? trailing,
  }) {
    return Card(
      color: context.palette.surfaceMuted,
      margin: EdgeInsets.only(bottom: context.s(10)),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          tilePadding: EdgeInsets.symmetric(horizontal: context.s(14)),
          childrenPadding: EdgeInsets.fromLTRB(
            context.s(14),
            0,
            context.s(14),
            context.s(14),
          ),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          subtitle: trailing == null
              ? null
              : Text(trailing, style: Theme.of(context).textTheme.bodySmall),
          children: [child],
        ),
      ),
    );
  }

  Widget _sifarmaDigits(BuildContext context) {
    final example = InventoryExporter.formatFixedWidth([
      (code: '3761988', quantity: 2),
    ], _sifarma).trimRight();
    return _accordion(
      title: 'Dígitos',
      trailing:
          'Código ${_sifarma.codeDigits} · quantidade ${_sifarma.quantityDigits}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DigitsStepper(
            label: 'Código',
            value: _sifarma.codeDigits,
            max: FileProfile.maxCodeDigits,
            onChanged: (v) => _setSifarma(_sifarma.copyWith(codeDigits: v)),
          ),
          SizedBox(height: context.s(8)),
          DigitsStepper(
            label: 'Quantidade',
            value: _sifarma.quantityDigits,
            max: FileProfile.maxQuantityDigits,
            onChanged: (v) => _setSifarma(_sifarma.copyWith(quantityDigits: v)),
          ),
          SizedBox(height: context.s(8)),
          Text(
            'Ex.: 2 caixas do NN 3761988 → $example',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _templateEditor(BuildContext context) {
    return _accordion(
      title: 'Editar modelo',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _templateController,
            maxLines: 4,
            decoration: const InputDecoration(),
          ),
          SizedBox(height: context.s(10)),
          Wrap(
            spacing: context.s(8),
            runSpacing: context.s(8),
            children: [
              for (final entry in _variables)
                _MiniVariableChip(
                  label: entry.$2,
                  onTap: () => _insertVariable(entry.$1),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final previewStyle = theme.textTheme.bodyMedium?.copyWith(
      fontFamily: 'monospace',
      color: context.palette.success,
    );
    final count = context.trPlural(
      count: widget.itemCount,
      oneSource: r'$count produto',
      otherSource: r'$count produtos',
      placeholder: 'count',
    );
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  context.s(18),
                  context.s(14),
                  context.s(18),
                  context.s(18),
                ),
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Voltar',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back),
                      ),
                      SizedBox(width: context.s(6)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Exportar inventário',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineSmall,
                            ),
                            MarqueeText(
                              '${widget.sessionName} · $count',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                      const TourHelpButton(topic: AppTourTopic.export),
                    ],
                  ),
                  SizedBox(height: context.s(20)),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.exportFormatSection,
                    child: Column(
                      children: [
                        _destination(
                          label: 'Sifarma (TXT)',
                          icon: Icons.local_pharmacy_outlined,
                          selected: _isSifarma,
                          onTap: () => _choose(
                            ExportFormat.sifarma,
                            ExportMode.standard,
                          ),
                        ),
                        _accordion(
                          title: 'Outros formatos',
                          initiallyExpanded: !_isSifarma,
                          child: Column(
                            children: [
                              _destination(
                                label: 'Folha de cálculo (CSV)',
                                icon: Icons.table_chart_outlined,
                                selected:
                                    _format == ExportFormat.csv &&
                                    _mode == ExportMode.standard,
                                onTap: () => _choose(
                                  ExportFormat.csv,
                                  ExportMode.standard,
                                ),
                              ),
                              _destination(
                                label: 'Texto (TXT)',
                                icon: Icons.article_outlined,
                                selected:
                                    _format == ExportFormat.txt &&
                                    _mode == ExportMode.standard,
                                onTap: () => _choose(
                                  ExportFormat.txt,
                                  ExportMode.standard,
                                ),
                              ),
                              _destination(
                                label: 'JSON',
                                icon: Icons.data_object,
                                selected:
                                    _format == ExportFormat.json &&
                                    _mode == ExportMode.standard,
                                onTap: () => _choose(
                                  ExportFormat.json,
                                  ExportMode.standard,
                                ),
                              ),
                              _destination(
                                label: 'Modelo personalizado',
                                icon: Icons.edit_note_rounded,
                                selected: _mode == ExportMode.custom,
                                onTap: () => _choose(
                                  ExportFormat.txt,
                                  ExportMode.custom,
                                ),
                              ),
                              for (final profile in _profiles)
                                _destination(
                                  label: profile.name,
                                  icon: Icons.tune_rounded,
                                  detail: '.${profile.extension}',
                                  selected:
                                      _mode == ExportMode.profile &&
                                      _profileId == profile.id,
                                  onTap: () => _choose(
                                    ExportFormat.txt,
                                    ExportMode.profile,
                                    profileId: profile.id,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: context.s(8)),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.exportModeSection,
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: Column(
                        children: [
                          if (_isSifarma) _sifarmaDigits(context),
                          if (_mode == ExportMode.custom)
                            _templateEditor(context),
                        ],
                      ),
                    ),
                  ),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.exportPreviewSection,
                    child: _accordion(
                      title: 'Pré-visualizar',
                      trailing: count,
                      child: ConstrainedBox(
                        // Altura fixa: o conteúdo desliza por dentro.
                        constraints: BoxConstraints(maxHeight: context.s(220)),
                        child: _isLoading
                            ? const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            : Scrollbar(
                                child: SingleChildScrollView(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SelectableText(
                                      _preview,
                                      style: previewStyle,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                context.s(18),
                context.s(8),
                context.s(18),
                context.s(14),
              ),
              child: Row(
                children: [
                  Pressable(
                    child: IconButton.outlined(
                      tooltip: 'Copiar texto',
                      style: IconButton.styleFrom(
                        minimumSize: const Size(52, 52),
                      ),
                      onPressed: _copy,
                      icon: const Icon(Icons.content_copy_outlined),
                    ),
                  ),
                  SizedBox(width: context.s(10)),
                  Expanded(
                    child: TourTargetAnchor(
                      targetId: AppTourTargetId.exportSaveButton,
                      child: Pressable(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 52),
                          ),
                          onPressed: _chooseExport,
                          icon: const Icon(Icons.ios_share_rounded),
                          label: const Text('Exportar', maxLines: 1),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.item,
    required this.summary,
    required this.resolution,
    required this.onTap,
    this.missingCnp = false,
    this.cnp,
  });

  /// CNP do produto, mostrado como o lote.
  final String? cnp;

  String? get _ean => InventoryExporter.gtinForDisplay(item.productCode);

  /// Título de um produto sem nome: o CNP; sem CNP, o EAN da caixa.
  String get _codeTitle => cnp != null
      ? 'CNP $cnp'
      : _ean != null
      ? 'EAN $_ean'
      : item.productCode;

  final InventoryItem item;
  final _EventSummary? summary;
  final MedicationResolution? resolution;
  final VoidCallback onTap;

  /// Sem CNP: não entra no ficheiro do Sifarma (marca discreta).
  final bool missingCnp;

  @override
  Widget build(BuildContext context) {
    final expiry = summary?.expiry;
    final metadata = resolution?.medication?.entry;
    final subtitle = [
      metadata?.activeSubstance,
      metadata?.strength,
      metadata?.pharmaceuticalForm,
      metadata?.presentation,
    ].whereType<String>().where((value) => value.isNotEmpty).join(' • ');
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MarqueeText(
                      metadata?.displayName ?? _codeTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (missingCnp)
                          _MetaPill(
                            label: 'Sem CNP',
                            color: context.palette.warningText,
                          ),
                        _MetaPill(label: _sourceLabel(resolution)),
                        // Sem nome, o título já é o CNP: aqui fica o EAN.
                        if (metadata == null && cnp != null && _ean != null)
                          _MetaPill(label: 'EAN $_ean'),
                        _MetaPill(
                          label: context.trFormat(r'Qtd $quantity', {
                            'quantity': item.qty,
                          }),
                        ),
                        if (cnp != null && metadata != null)
                          _MetaPill(label: 'CNP $cnp'),
                        if (summary?.lot != null && summary!.lot!.isNotEmpty)
                          _MetaPill(
                            label: context.trFormat(r'Lote $lot', {
                              'lot': summary!.lot!,
                            }),
                          ),
                      ],
                    ),
                    if (expiry != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        context.trFormat(r'Validade $expiry', {
                          'expiry': MaterialLocalizations.of(
                            context,
                          ).formatCompactDate(expiry),
                        }),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.palette.warningText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: context.palette.textMuted),
            ],
          ),
        ),
      ),
    );
  }

  String _sourceLabel(MedicationResolution? resolution) {
    switch (resolution?.preferredSourceName) {
      case MedicationSource.csvManual:
        return 'CSV';
      case MedicationSource.photoConfirmed:
        return 'Identificação confirmada';
      case MedicationSource.infarmed:
        return 'INFARMED';
      case MedicationSource.ema:
        return 'EMA';
      case MedicationSource.gepir:
        return 'GEPIR';
      default:
        return 'Sem catálogo';
    }
  }
}

class _ReadCard extends StatelessWidget {
  const _ReadCard({
    required this.event,
    required this.resolution,
    required this.onDelete,
  });

  final ScanEvent event;
  final MedicationResolution? resolution;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final metadata = resolution?.medication?.entry;
    final subtitleParts = <String>[
      if (metadata?.activeSubstance != null &&
          metadata!.activeSubstance!.isNotEmpty)
        metadata.activeSubstance!,
      if (event.serialNumber != null && event.serialNumber!.isNotEmpty)
        context.trFormat(r'SN $serialNumber', {
          'serialNumber': event.serialNumber,
        }),
      if (event.lot != null && event.lot!.isNotEmpty)
        context.trFormat(r'Lote $lot', {'lot': event.lot}),
      if (event.expiry != null)
        context.trFormat(r'Validade $expiry', {
          'expiry':
              '${event.expiry!.day.toString().padLeft(2, '0')}/${event.expiry!.month.toString().padLeft(2, '0')}/${event.expiry!.year}',
        }),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: context.palette.surfaceMuted,
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: Text(
                event.codeType == CodeType.gtin ? 'DM' : '1D',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    metadata?.displayName ?? event.productCode,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitleParts.isEmpty
                        ? 'Sem detalhes adicionais'
                        : subtitleParts.join(' • '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            IconButton(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.query, required this.onClearQuery});

  final String query;
  final VoidCallback onClearQuery;

  @override
  Widget build(BuildContext context) {
    final hasQuery = query.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 36),
      child: Column(
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 68,
            color: context.palette.textMuted,
          ),
          const SizedBox(height: 18),
          Text(
            hasQuery ? 'Sem resultados' : 'Ainda não há leituras',
            style: Theme.of(context).textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          Text(
            hasQuery
                ? 'A pesquisa não encontrou produtos ou leituras com esse termo.'
                : 'Abra o scanner para começar a contar.',
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          if (hasQuery) ...[
            const SizedBox(height: 16),
            TextButton(
              onPressed: onClearQuery,
              child: const Text('Limpar pesquisa'),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 6),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ],
    );
  }
}

class _PillTab extends StatelessWidget {
  const _PillTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? context.palette.surfaceMuted
              : context.palette.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: selected
                ? context.palette.textPrimary
                : context.palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.warning = false,
  });

  final String label;
  final bool selected;
  final bool warning;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color background;
    final Color foreground;
    if (selected) {
      background = warning ? context.palette.warning : context.palette.accent;
      foreground = warning
          ? context.palette.warningText
          : context.palette.accentInk;
    } else {
      background = context.palette.surface;
      foreground = context.palette.textPrimary;
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Ink(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(color: foreground),
        ),
      ),
    );
  }
}

class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.controller, required this.scannerOpen});

  final MobileScannerController? controller;
  final bool scannerOpen;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    if (controller == null) {
      return const Tooltip(
        message: 'Lanterna indisponível neste dispositivo',
        child: _TorchToggleChip(enabled: false, isOn: false, onTap: null),
      );
    }
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: controller,
      builder: (context, state, child) {
        final torchState = state.torchState;
        final canToggle = scannerOpen && torchState != TorchState.unavailable;
        final isOn = torchState == TorchState.on;
        final chip = _TorchToggleChip(
          enabled: canToggle,
          isOn: isOn,
          onTap: canToggle ? () => controller.toggleTorch() : null,
        );
        return canToggle
            ? chip
            : Tooltip(
                message: 'Lanterna indisponível neste dispositivo',
                child: chip,
              );
      },
    );
  }
}

class _TorchToggleChip extends StatelessWidget {
  const _TorchToggleChip({
    required this.enabled,
    required this.isOn,
    required this.onTap,
  });

  final bool enabled;
  final bool isOn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final background = enabled
        ? Colors.black.withValues(alpha: 0.36)
        : Colors.black.withValues(alpha: 0.22);
    final foreground = enabled ? Colors.white : Colors.white54;
    return SizedBox.square(
      dimension: 44,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Center(
            child: Icon(
              isOn ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}

class _ScannerOverlayViewState {
  const _ScannerOverlayViewState({
    required this.visualState,
    required this.title,
    required this.modeHint,
    required this.feedbackText,
  });

  final ScannerVisualState visualState;
  final String title;
  final String modeHint;
  final String feedbackText;

  @override
  bool operator ==(Object other) {
    return other is _ScannerOverlayViewState &&
        other.visualState == visualState &&
        other.title == title &&
        other.modeHint == modeHint &&
        other.feedbackText == feedbackText;
  }

  @override
  int get hashCode => Object.hash(visualState, title, modeHint, feedbackText);
}

/// Faixa de estado no topo da câmara (o que está à vista ou a última
/// leitura). As molduras dos códigos são desenhadas por [ScanOverlay].
class _ScannerOverlay extends StatelessWidget {
  const _ScannerOverlay({
    required this.visualState,
    required this.title,
    required this.feedback,
  });

  final ScannerVisualState visualState;
  final String title;
  final String feedback;

  @override
  Widget build(BuildContext context) {
    final accent = switch (visualState) {
      ScannerVisualState.searching => Colors.white,
      ScannerVisualState.detected => const Color(0xFF8BD7FF),
      ScannerVisualState.reading => const Color(0xFFFFD166),
      ScannerVisualState.read => const Color(0xFF5CE1A8),
      ScannerVisualState.paused => Colors.white70,
      ScannerVisualState.error => const Color(0xFFFF8A80),
    };
    final icon = switch (visualState) {
      ScannerVisualState.read => Icons.check_circle_rounded,
      ScannerVisualState.error => Icons.error_outline_rounded,
      ScannerVisualState.paused => Icons.pause_circle_outline_rounded,
      ScannerVisualState.detected => Icons.center_focus_strong_rounded,
      _ => Icons.qr_code_scanner_rounded,
    };
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accent.withValues(alpha: 0.7)),
        ),
        child: Row(
          children: [
            Icon(icon, color: accent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(color: Colors.white),
              ),
            ),
            if (feedback.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                feedback,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Imagem da câmara no browser. O elemento <video> ocupa a caixa toda com
/// object-fit: cover (ver o plugin web), por isso os cantos dos códigos,
/// em pixels do vídeo, convertem-se para o ecrã com a mesma conta "cover".
class _WebCameraFeed extends StatefulWidget {
  const _WebCameraFeed({
    required this.controller,
    required this.onCapture,
    required this.describeError,
  });

  final MobileScannerController controller;
  final ValueChanged<BarcodeCapture> onCapture;
  final String Function(MobileScannerException?) describeError;

  @override
  State<_WebCameraFeed> createState() => _WebCameraFeedState();
}

class _WebCameraFeedState extends State<_WebCameraFeed> {
  StreamSubscription<BarcodeCapture>? _subscription;

  void _listen() {
    _subscription = widget.controller.barcodes.listen(
      (capture) => widget.onCapture(capture),
    );
  }

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant _WebCameraFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      unawaited(_subscription?.cancel());
      _listen();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: widget.controller,
      builder: (context, state, child) {
        if (state.error != null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                widget.describeError(state.error),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          );
        }
        return AnimatedOpacity(
          opacity: state.isRunning ? 1 : 0,
          duration: const Duration(milliseconds: 300),
          child: child,
        );
      },
      child: SizedBox.expand(
        child: MobileScannerPlatform.instance.buildCameraView(),
      ),
    );
  }
}

/// Última leitura em destaque no painel do leitor.
class _LastReadCard extends StatelessWidget {
  const _LastReadCard({
    super.key,
    required String this.name,
    required int this.total,
    required VoidCallback this.onUndo,
  });

  const _LastReadCard.empty({super.key})
    : name = null,
      total = null,
      onUndo = null;

  final String? name;
  final int? total;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    if (name == null) {
      return Container(
        padding: EdgeInsets.all(context.s(14)),
        decoration: BoxDecoration(
          color: palette.surfaceMuted,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            const Icon(Icons.qr_code_scanner_rounded),
            SizedBox(width: context.s(12)),
            Expanded(
              child: Text(
                'Aponte a câmara às caixas. Cada código lido aparece aqui.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      );
    }
    const green = Color(0xFF5CE1A8);
    return Container(
      padding: EdgeInsets.fromLTRB(
        context.s(14),
        context.s(10),
        context.s(6),
        context.s(10),
      ),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: green.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded, color: green, size: 28),
          SizedBox(width: context.s(12)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MarqueeText(name!, style: theme.textTheme.titleSmall),
                AnimatedCount(
                  total == 1 ? '1 embalagem' : '$total embalagens',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Pressable(
            child: TextButton.icon(
              onPressed: onUndo,
              icon: const Icon(Icons.undo_rounded),
              label: const Text('Anular'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionSettingsSheet extends StatefulWidget {
  const _SessionSettingsSheet({
    required this.barcodeQuantityPromptEnabled,
    required this.onBarcodeQuantityPromptChanged,
  });

  final bool barcodeQuantityPromptEnabled;
  final ValueChanged<bool> onBarcodeQuantityPromptChanged;

  @override
  State<_SessionSettingsSheet> createState() => _SessionSettingsSheetState();
}

class _SessionSettingsSheetState extends State<_SessionSettingsSheet> {
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Definições do inventário',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          const Text('Leitura automática de códigos de barras e Data Matrix.'),
          const SizedBox(height: 12),
          const Text(
            'Ao repetir um código de barras, confirme o total de embalagens. O intervalo entre leituras é ajustável nas Definições da app.',
          ),
        ],
      ),
    ),
  );
}

/// Pergunta simples quando um código de barras se repete:
/// "Já tem 3. Juntar mais?" — ou foi engano (lida a mesma caixa).
/// Devolve quantas embalagens juntar (0 ou null = não mexer).
enum _SkippedChoice { cancel, saveAnyway, writeCnp }

/// O que aconteceu ao ficheiro exportado.
enum ExportOutcome { downloaded, shared, cancelled }

class _BarcodeQuantitySheet extends StatefulWidget {
  const _BarcodeQuantitySheet({
    required this.name,
    this.cnp,
    this.note,
    required this.code,
    required this.alreadyCounted,
    required this.inView,
  });

  final String name;

  /// Explicação curta por baixo do nome (ex.: DataMatrix sem série).
  final String? note;

  /// CNP já conhecido deste produto (null = ainda falta).
  final String? cnp;
  final String code;
  final int alreadyCounted;
  final int inView;

  @override
  State<_BarcodeQuantitySheet> createState() => _BarcodeQuantitySheetState();
}

class _BarcodeQuantitySheetState extends State<_BarcodeQuantitySheet> {
  // Sem valor escolhido à partida: a pessoa diz sempre quantas são.
  int _add = 0;
  final TextEditingController _field = TextEditingController();

  String _boxes(int n) => n == 1 ? '1 caixa' : '$n caixas';

  void _set(int value, {bool fromField = false}) {
    final next = value.clamp(0, 999);
    setState(() => _add = next);
    if (!fromField) {
      _field.text = '$next';
      _field.selection = TextSelection.collapsed(offset: _field.text.length);
    }
  }

  Widget _operator(ThemeData theme, String symbol) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 30, 6, 0),
    child: Text(symbol, style: theme.textTheme.headlineSmall),
  );

  /// Fecha o teclado antes da gaveta, para não ficar o espaço dele.
  void _close(int value) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(value);
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final base = widget.alreadyCounted;
    final isRepeat = base > 0;
    final valid = _add >= 1;
    final unusual = _add > 50;
    final field = TextField(
      key: const ValueKey('barcode-quantity-field'),
      controller: _field,
      autofocus: true,
      textAlign: TextAlign.center,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(3),
      ],
      style: theme.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      decoration: const InputDecoration(
        isDense: true,
        hintText: '?',
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      ),
      onChanged: (text) => _set(int.tryParse(text) ?? 0, fromField: true),
      onSubmitted: (_) {
        if (_add >= 1) _close(_add);
      },
    );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.s(20),
          0,
          context.s(20),
          context.s(20) + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              SizedBox(height: context.s(2)),
              Text(
                widget.cnp != null ? 'CNP ${widget.cnp}' : 'Sem CNP',
                key: const ValueKey('barcode-quantity-cnp'),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: widget.cnp != null ? null : palette.warningText,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (widget.note != null) ...[
                SizedBox(height: context.s(4)),
                Text(widget.note!, style: theme.textTheme.bodySmall),
              ],
              SizedBox(height: context.s(12)),
              Text(
                isRepeat ? 'Quantas junta?' : 'Quantas caixas?',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: context.s(16)),
              if (isRepeat)
                // Conta à vista: já contadas + estas = ficam.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _QuantityTile(
                        label: 'Já contadas',
                        child: Text(
                          '$base',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    _operator(theme, '+'),
                    Expanded(
                      child: _QuantityTile(
                        label: 'Juntar',
                        highlighted: true,
                        child: field,
                      ),
                    ),
                    _operator(theme, '='),
                    Expanded(
                      child: _QuantityTile(
                        label: 'Ficam',
                        child: Text(
                          _add == 0 ? '–' : '${base + _add}',
                          key: const ValueKey('barcode-quantity-total'),
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else
                Center(
                  child: SizedBox(
                    width: context.s(140),
                    child: _QuantityTile(
                      label: 'Caixas',
                      highlighted: true,
                      child: field,
                    ),
                  ),
                ),
              SizedBox(height: context.s(10)),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Menos uma',
                    iconSize: 30,
                    onPressed: _add > 1 ? () => _set(_add - 1) : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  SizedBox(width: context.s(24)),
                  IconButton.filledTonal(
                    tooltip: 'Mais uma',
                    iconSize: 30,
                    onPressed: _add < 999 ? () => _set(_add + 1) : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              if (unusual) ...[
                SizedBox(height: context.s(10)),
                Text(
                  'São mesmo $_add caixas? Confirme o número.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              SizedBox(height: context.s(18)),
              Pressable(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: valid ? () => _close(_add) : null,
                  icon: const Icon(Icons.check_rounded),
                  label: Text(
                    !valid
                        ? (isRepeat
                              ? 'Escreva quantas junta'
                              : 'Escreva quantas caixas')
                        : isRepeat
                        ? 'Juntar $_add · ficam ${base + _add}'
                        : 'Contar ${_boxes(_add)}',
                    maxLines: 1,
                  ),
                ),
              ),
              SizedBox(height: context.s(10)),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: () => _close(0),
                icon: Icon(isRepeat ? Icons.undo_rounded : Icons.close_rounded),
                label: Text(
                  isRepeat ? 'Foi engano, não juntar' : 'Não contar',
                  maxLines: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Um número da conta da quantidade, com o nome por cima.
class _QuantityTile extends StatelessWidget {
  const _QuantityTile({
    required this.label,
    required this.child,
    this.highlighted = false,
  });

  final String label;
  final Widget child;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    return Column(
      children: [
        Text(label, style: theme.textTheme.labelMedium),
        const SizedBox(height: 4),
        Container(
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.surfaceMuted,
            borderRadius: BorderRadius.circular(12),
            border: highlighted
                ? Border.all(color: palette.accent, width: 2)
                : null,
          ),
          child: child,
        ),
      ],
    );
  }
}

/// "Esta caixa já foi contada pelo código de barras?" — o DataMatrix de uma
/// caixa que talvez já tenha entrado pelo código de barras.
class _SameBoxSheet extends StatelessWidget {
  const _SameBoxSheet({required this.name, required this.byBarcode});

  final String name;
  final int byBarcode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.s(20),
          context.s(8),
          context.s(20),
          context.s(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(name, style: theme.textTheme.titleMedium),
            SizedBox(height: context.s(6)),
            Text(
              'Já contou esta caixa pelo código de barras?',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: context.s(6)),
            Text(
              byBarcode == 1
                  ? '1 caixa contada pelo código de barras.'
                  : '$byBarcode caixas contadas pelo código de barras.',
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: context.s(18)),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Sim, é a mesma', maxLines: 1),
            ),
            SizedBox(height: context.s(10)),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Não, é outra (+1)', maxLines: 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, this.color});

  final String label;

  /// Cor do texto e do contorno (ex.: aviso); null = discreto.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: context.palette.surfaceMuted,
        borderRadius: BorderRadius.circular(999),
        border: color == null ? null : Border.all(color: color!, width: 1),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
      ),
    );
  }
}

class _MiniVariableChip extends StatelessWidget {
  const _MiniVariableChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: context.palette.surface,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label, style: Theme.of(context).textTheme.bodySmall),
      ),
    );
  }
}

class _EventSummary {
  const _EventSummary({required this.latestScanAt, this.expiry, this.lot});

  final DateTime latestScanAt;
  final DateTime? expiry;
  final String? lot;

  _EventSummary copyWith({
    DateTime? latestScanAt,
    DateTime? expiry,
    String? lot,
  }) {
    return _EventSummary(
      latestScanAt: latestScanAt ?? this.latestScanAt,
      expiry: expiry ?? this.expiry,
      lot: lot ?? this.lot,
    );
  }
}
