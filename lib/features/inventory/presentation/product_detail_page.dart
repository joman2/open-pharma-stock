import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/tour/app_tour_state.dart';
import '../../../app/tour/app_tour_targets.dart';
import '../../../app/tour/tour_help_button.dart';
import '../../../app/ui/motion.dart';
import '../../../core/gs1/scan_normalizer.dart';
import '../../../export/cnp_links.dart';
import '../../../export/inventory_exporter.dart';
import '../../../l10n/localized_text.dart';
import '../../medication_catalog/application/lookup_hints.dart';
import '../../medication_catalog/domain/medication_enrichment_service.dart';
import '../../medication_catalog/domain/models.dart';
import '../../medication_catalog/photo/box_ocr_service.dart';
import '../../medication_catalog/photo/box_photo_fields.dart';
import '../domain/inventory_repository.dart';
import '../domain/models.dart';
import 'cnp_sheet.dart';
import 'read_code_card.dart';

class ProductDetailPage extends StatefulWidget {
  const ProductDetailPage({
    super.key,
    required this.repository,
    required this.enrichmentService,
    required this.session,
    required this.item,
    this.boxOcrService,
    this.cnpLinks,
  });

  final InventoryRepository repository;
  final MedicationEnrichmentService enrichmentService;
  final InventorySession session;
  final InventoryItem item;
  final BoxOcrService? boxOcrService;

  /// Ligações EAN → CNP guardadas no telemóvel (para mostrar e escrever o CNP).
  final CnpLinks? cnpLinks;

  @override
  State<ProductDetailPage> createState() => _ProductDetailPageState();
}

class _ProductDetailPageState extends State<ProductDetailPage> {
  final List<ScanEvent> _events = [];
  final Map<String, ScanSnapshot> _snapshots = {};
  late final BoxOcrService _boxOcrService;
  MedicationResolution? _resolution;
  bool _photoIdentificationBusy = false;
  String _photoIdentificationProgress = '';
  int _photoJobId = 0;

  @override
  void initState() {
    super.initState();
    _boxOcrService = widget.boxOcrService ?? createBoxOcrService();
    unawaited(_loadData());
  }

  @override
  void dispose() {
    _photoJobId += 1;
    unawaited(_boxOcrService.cancel());
    super.dispose();
  }

  Future<void> _loadData() async {
    await _loadEvents();
    await _loadResolution(triggerBackground: true);
  }

  Future<void> _loadEvents() async {
    final events = await widget.repository.listEventsForProduct(
      widget.session.id,
      widget.item.productCode,
    );
    final snapshots = <String, ScanSnapshot>{};
    for (final event in events) {
      final snapshot = await widget.repository.getSnapshot(event.id);
      if (snapshot != null) snapshots[event.id] = snapshot;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _events
        ..clear()
        ..addAll(events);
      _snapshots
        ..clear()
        ..addAll(snapshots);
    });
  }

  Future<void> _loadResolution({required bool triggerBackground}) async {
    final hints = _events.isEmpty
        ? LookupHints.fromInventoryItem(widget.item)
        : LookupHints.fromScanEvent(_events.first);
    final resolution = await widget.enrichmentService.resolveNow(hints);
    if (!mounted) {
      return;
    }
    setState(() {
      _resolution = resolution;
    });
    if (triggerBackground && !resolution.isResolved) {
      await widget.enrichmentService.ensureEnrichedInBackground(hints);
      if (mounted) {
        await _loadResolution(triggerBackground: false);
      }
    }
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
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Leitura apagada.')));
      }
    }
  }

  Future<void> _openUrl(String? url) async {
    if (url == null || url.isEmpty) {
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _identifyFromPhoto() async {
    if (_photoIdentificationBusy) {
      return;
    }
    final jobId = ++_photoJobId;
    setState(() {
      _photoIdentificationBusy = true;
      _photoIdentificationProgress = 'A aguardar fotografia…';
    });
    try {
      final raw = await _boxOcrService
          .pickAndRecognize(
            onProgress: (status) {
              if (mounted && jobId == _photoJobId) {
                setState(() => _photoIdentificationProgress = status);
              }
            },
          )
          .timeout(
            const Duration(seconds: 60),
            onTimeout: () async {
              await _boxOcrService.cancel();
              throw TimeoutException(
                'O reconhecimento excedeu 60 segundos e foi terminado.',
              );
            },
          );
      final result = jsonDecode(raw) as Map<String, dynamic>;
      final text = result['text'] as String? ?? '';
      final previewDataUrl = result['previewDataUrl'] as String?;
      if (!mounted || jobId != _photoJobId) {
        return;
      }
      setState(() {
        _photoIdentificationBusy = false;
        _photoIdentificationProgress = '';
      });
      await _openPhotoReview(
        fields: BoxPhotoFields.fromText(text),
        recognizedText: text,
        previewBytes: previewDataUrl != null && previewDataUrl.isNotEmpty
            ? _bytesFromDataUrl(previewDataUrl)
            : null,
      );
    } catch (error) {
      final wasCancelled = error.toString().toLowerCase().contains('cancelad');
      if (mounted && !wasCancelled) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(r'Foto não identificada: $error', {
                'error': error,
              }),
            ),
          ),
        );
      }
    } finally {
      if (mounted && jobId == _photoJobId) {
        setState(() {
          _photoIdentificationBusy = false;
          _photoIdentificationProgress = '';
        });
      }
    }
  }

  Future<void> _cancelPhotoIdentification() async {
    if (!_photoIdentificationBusy) {
      return;
    }
    setState(() => _photoIdentificationProgress = 'A cancelar…');
    await _boxOcrService.cancel();
  }

  Future<void> _cancelReviewPhoto() async {
    _photoJobId += 1;
    await _boxOcrService.cancel();
  }

  Future<void> _openManualEntry() async {
    final metadata = _resolution?.medication?.entry;
    await _openPhotoReview(
      fields: BoxPhotoFields(
        displayName: metadata?.displayName ?? '',
        strength: metadata?.strength ?? '',
        pharmaceuticalForm: metadata?.pharmaceuticalForm ?? '',
        presentation: metadata?.presentation ?? '',
        activeSubstance: metadata?.activeSubstance ?? '',
        holder: metadata?.holder ?? '',
      ),
      recognizedText: '',
      previewBytes: null,
    );
  }

  Future<void> _openPhotoReview({
    required BoxPhotoFields fields,
    required String recognizedText,
    required Uint8List? previewBytes,
  }) async {
    final confirmed = await showDialog<_ConfirmedPhotoFields>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PhotoReviewDialog(
        fields: fields,
        recognizedText: recognizedText,
        previewBytes: previewBytes,
        onAddPhoto: _identifyAdditionalPhoto,
        onCancelPhoto: _cancelReviewPhoto,
      ),
    );
    if (confirmed == null) {
      return;
    }
    await widget.enrichmentService.saveConfirmedPhotoIdentification(
      hints: _events.isEmpty
          ? LookupHints.fromInventoryItem(widget.item)
          : LookupHints.fromScanEvent(_events.first),
      displayName: confirmed.displayName,
      strength: confirmed.strength,
      pharmaceuticalForm: confirmed.pharmaceuticalForm,
      presentation: confirmed.presentation,
      activeSubstance: confirmed.activeSubstance,
      holder: confirmed.holder,
    );
    await _loadResolution(triggerBackground: false);
  }

  Future<_PhotoOcrCapture?> _identifyAdditionalPhoto(
    void Function(String status) onProgress,
  ) async {
    if (_photoIdentificationBusy) {
      return null;
    }
    final jobId = ++_photoJobId;
    setState(() => _photoIdentificationBusy = true);
    try {
      final raw = await _boxOcrService.pickAndRecognize(onProgress: onProgress);
      if (!mounted || jobId != _photoJobId) {
        return null;
      }
      final result = jsonDecode(raw) as Map<String, dynamic>;
      final previewDataUrl = result['previewDataUrl'] as String?;
      return _PhotoOcrCapture(
        fields: BoxPhotoFields.fromText(result['text'] as String? ?? ''),
        text: result['text'] as String? ?? '',
        previewBytes: previewDataUrl != null && previewDataUrl.isNotEmpty
            ? _bytesFromDataUrl(previewDataUrl)
            : null,
      );
    } finally {
      if (mounted && jobId == _photoJobId) {
        setState(() => _photoIdentificationBusy = false);
      }
    }
  }

  Uint8List _bytesFromDataUrl(String dataUrl) {
    final separator = dataUrl.indexOf(',');
    if (separator < 0) {
      return Uint8List(0);
    }
    return base64Decode(dataUrl.substring(separator + 1));
  }

  /// CNP deste produto: do DataMatrix (AI 714), guardado para o EAN, ou o
  /// próprio código quando já é o NN.
  String? get _cnp {
    for (final event in _events) {
      if (event.isDeleted) continue;
      final cnp = cnpFromGs1(event.raw);
      if (cnp != null) return cnp;
    }
    final linked = widget.cnpLinks?.cnpFor(widget.item.productCode);
    if (linked != null) return linked;
    return CnpLinks.isValidCnp(widget.item.productCode)
        ? widget.item.productCode
        : null;
  }

  /// CNP escrito à mão (guardado no telemóvel), não lido do DataMatrix.
  bool get _cnpIsManual {
    final hasDataMatrixCnp = _events.any(
      (event) => !event.isDeleted && cnpFromGs1(event.raw) != null,
    );
    return !hasDataMatrixCnp &&
        widget.cnpLinks?.cnpFor(widget.item.productCode) != null;
  }

  Future<void> _editCnp() async {
    final links = widget.cnpLinks;
    final current = links?.cnpFor(widget.item.productCode);
    if (links == null || current == null) return;
    final choice = await showAppBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) => SafeArea(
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
              Text(
                'CNP $current',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SizedBox(height: context.s(4)),
              SizedBox(height: context.s(12)),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: () => Navigator.of(context).pop('edit'),
                icon: const Icon(Icons.edit_rounded),
                label: const Text('Corrigir CNP'),
              ),
              SizedBox(height: context.s(10)),
              OutlinedButton.icon(
                key: const Key('product-cnp-delete'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: () => Navigator.of(context).pop('delete'),
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Apagar CNP'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'edit') {
      await _writeCnp();
    } else if (choice == 'delete') {
      await links.unlink(widget.item.productCode);
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('CNP apagado')));
    }
  }

  Future<void> _writeCnp() async {
    final links = widget.cnpLinks;
    if (links == null) return;
    final cnp = await askCnp(
      context,
      name:
          _resolution?.medication?.entry.displayName ?? widget.item.productCode,
      productCode: widget.item.productCode,
    );
    if (cnp == null) return;
    await links.link(widget.item.productCode, cnp);
    if (mounted) setState(() {});
  }

  Future<void> _showReadDetails(ScanEvent event) {
    final snapshot = _snapshots[event.id];
    return showAppBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      isScrollControlled: true,
      builder: (context) => _ReadDetailsSheet(event: event, snapshot: snapshot),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metadata = _resolution?.medication?.entry;
    final firstActiveEvent = _events
        .where((event) => !event.isDeleted)
        .firstOrNull;
    final photoAvailable =
        (kIsWeb && const bool.fromEnvironment('ENABLE_BOX_OCR')) ||
        widget.boxOcrService != null;
    final hasName = metadata?.displayName.trim().isNotEmpty ?? false;
    final name = hasName ? metadata!.displayName : 'Produto sem nome';
    final cnp = _cnp;
    final ean = InventoryExporter.gtinForDisplay(widget.item.productCode);
    final activeReads = _events.where((event) => !event.isDeleted).length;

    final fields = <(String, String?)>[
      ('Substância ativa', metadata?.activeSubstance),
      ('Dosagem', metadata?.strength),
      ('Forma', metadata?.pharmaceuticalForm),
      ('Apresentação', metadata?.presentation),
      ('Titular', metadata?.holder),
    ];
    final known = [
      for (final (label, value) in fields)
        if (value != null && value.trim().isNotEmpty) (label, value),
    ];
    final missing = [
      for (final (label, value) in fields)
        if (value == null || value.trim().isEmpty) label,
    ];
    final links = <(String, String?)>[
      ('Folheto informativo', metadata?.leafletUrl),
      ('RCM', metadata?.rcmUrl),
      ('Página da fonte', metadata?.sourceUrl),
    ].where((link) => link.$2 != null && link.$2!.isNotEmpty).toList();

    final identifyActions = _photoIdentificationBusy
        ? Card(
            child: Padding(
              padding: EdgeInsets.all(context.s(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const LinearProgressIndicator(),
                  SizedBox(height: context.s(10)),
                  Text(_photoIdentificationProgress),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _cancelPhotoIdentification,
                      child: const Text('Cancelar'),
                    ),
                  ),
                ],
              ),
            ),
          )
        : TourTargetAnchor(
            targetId: AppTourTargetId.productDetailIdentifyActions,
            child: Row(
              children: [
                if (photoAvailable)
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _identifyFromPhoto,
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('Fotografar', maxLines: 1),
                    ),
                  ),
                if (photoAvailable) SizedBox(width: context.s(10)),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openManualEntry,
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(
                      hasName ? 'Corrigir' : 'Preencher',
                      maxLines: 1,
                    ),
                  ),
                ),
              ],
            ),
          );

    return Scaffold(
      body: SafeArea(
        child: ListView(
          cacheExtent: 2400,
          padding: EdgeInsets.fromLTRB(
            context.s(12),
            context.s(8),
            context.s(16),
            context.s(28),
          ),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back),
                ),
                const Spacer(),
                const TourHelpButton(topic: AppTourTopic.productDetail),
              ],
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: context.s(6)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TourTargetAnchor(
                    targetId: AppTourTargetId.productDetailMetadataCard,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: hasName ? null : AppPalette.textSecondary,
                          ),
                        ),
                        SizedBox(height: context.s(6)),
                        Text(
                          widget.item.qty == 1
                              ? '1 caixa em ${widget.session.name}'
                              : '${widget.item.qty} caixas em ${widget.session.name}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: AppPalette.textSecondary,
                          ),
                        ),
                        SizedBox(height: context.s(14)),
                        Wrap(
                          spacing: context.s(8),
                          runSpacing: context.s(8),
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (cnp != null)
                              _CodeChip(
                                key: const Key('product-cnp-chip'),
                                label: 'CNP',
                                value: cnp,
                                // Só o CNP escrito à mão se pode mudar; o do
                                // DataMatrix português (714) é da caixa.
                                onTap: _cnpIsManual ? _editCnp : null,
                              )
                            else if (widget.cnpLinks != null)
                              ActionChip(
                                avatar: const Icon(Icons.warning_amber_rounded),
                                label: const Text('Falta o CNP · Escrever'),
                                onPressed: _writeCnp,
                              ),
                            if (ean != null)
                              _CodeChip(label: 'EAN', value: ean),
                          ],
                        ),
                        if (known.isNotEmpty) ...[
                          SizedBox(height: context.s(16)),
                          for (final (label, value) in known)
                            _FieldLine(label: label, value: value),
                        ],
                        if (metadata?.imageUrl?.isNotEmpty ?? false) ...[
                          SizedBox(height: context.s(8)),
                          _MedicationImage(
                            imageUrl: metadata!.imageUrl,
                            displayName: name,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!hasName) ...[
                    SizedBox(height: context.s(16)),
                    identifyActions,
                  ],
                  if (firstActiveEvent != null) ...[
                    SizedBox(height: context.s(12)),
                    Card(
                      child: Padding(
                        padding: EdgeInsets.all(context.s(14)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Código da caixa',
                              style: theme.textTheme.titleMedium,
                            ),
                            SizedBox(height: context.s(2)),
                            Text(
                              'Leia no Sifarma para ver o CNP.',
                              style: theme.textTheme.bodySmall,
                            ),
                            SizedBox(height: context.s(10)),
                            ReadCodeCard(
                              key: const Key('product-read-code'),
                              productCode: widget.item.productCode,
                              dataMatrixRaw: latestDataMatrixRaw(
                                _events
                                    .where((event) => !event.isDeleted)
                                    .map((event) => event.raw),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  SizedBox(height: context.s(12)),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.productDetailExternalLinksRow,
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: ExpansionTile(
                        key: const Key('product-more-info'),
                        shape: const Border(),
                        collapsedShape: const Border(),
                        title: const Text('Mais informação'),
                        subtitle: Text(
                          links.isEmpty
                              ? 'Origem dos dados, códigos'
                              : 'Folheto, RCM, origem dos dados',
                          style: theme.textTheme.bodySmall,
                        ),
                        childrenPadding: EdgeInsets.fromLTRB(
                          context.s(16),
                          0,
                          context.s(16),
                          context.s(16),
                        ),
                        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (label, url) in links)
                            Padding(
                              padding: EdgeInsets.only(bottom: context.s(8)),
                              child: OutlinedButton.icon(
                                onPressed: () => _openUrl(url),
                                icon: const Icon(Icons.open_in_new, size: 18),
                                label: Text(label, maxLines: 1),
                              ),
                            ),
                          if (missing.isNotEmpty)
                            _FieldLine(
                              label: 'Sem informação',
                              value: missing.join(', '),
                            ),
                          if (links.isEmpty)
                            const _FieldLine(
                              label: 'Folheto e RCM',
                              value: 'Sem ligação',
                            ),
                          _FieldLine(
                            label: 'Origem dos dados',
                            value: _sourceLabel(_resolution),
                          ),
                          _FieldLine(
                            label: 'Código guardado',
                            value:
                                '${widget.item.productCode} (${widget.item.codeType})',
                          ),
                          if (hasName) ...[
                            SizedBox(height: context.s(8)),
                            identifyActions,
                          ],
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: context.s(20)),
                  Text(
                    'Leituras ($activeReads)',
                    style: theme.textTheme.titleMedium,
                  ),
                  SizedBox(height: context.s(8)),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.productDetailTimelineList,
                    child: _events.isEmpty
                        ? Padding(
                            padding: EdgeInsets.all(context.s(20)),
                            child: const Text(
                              'Sem leituras para este produto',
                              textAlign: TextAlign.center,
                            ),
                          )
                        : Card(
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                for (final event in _events)
                                  _EventTile(
                                    event: event,
                                    snapshot: _snapshots[event.id],
                                    anchorDelete: identical(
                                      event,
                                      firstActiveEvent,
                                    ),
                                    onDelete: event.isDeleted
                                        ? null
                                        : () => _deleteEvent(event),
                                    onOpen: () => _showReadDetails(event),
                                  ),
                              ],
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

class _ConfirmedPhotoFields {
  const _ConfirmedPhotoFields({
    required this.displayName,
    required this.strength,
    required this.pharmaceuticalForm,
    required this.presentation,
    required this.activeSubstance,
    required this.holder,
  });

  final String displayName;
  final String strength;
  final String pharmaceuticalForm;
  final String presentation;
  final String activeSubstance;
  final String holder;
}

class _PhotoOcrCapture {
  const _PhotoOcrCapture({
    required this.fields,
    required this.text,
    required this.previewBytes,
  });

  final BoxPhotoFields fields;
  final String text;
  final Uint8List? previewBytes;
}

class _PhotoReviewDialog extends StatefulWidget {
  const _PhotoReviewDialog({
    required this.fields,
    required this.recognizedText,
    required this.previewBytes,
    required this.onAddPhoto,
    required this.onCancelPhoto,
  });

  final BoxPhotoFields fields;
  final String recognizedText;
  final Uint8List? previewBytes;
  final Future<_PhotoOcrCapture?> Function(void Function(String status))
  onAddPhoto;
  final Future<void> Function() onCancelPhoto;

  @override
  State<_PhotoReviewDialog> createState() => _PhotoReviewDialogState();
}

class _PhotoReviewDialogState extends State<_PhotoReviewDialog> {
  late final TextEditingController _name;
  late final TextEditingController _strength;
  late final TextEditingController _form;
  late final TextEditingController _presentation;
  late final TextEditingController _substance;
  late final TextEditingController _holder;
  bool _nameHasError = false;
  bool _addingPhoto = false;
  String _photoProgress = '';
  int _photoCount = 0;
  late final List<String> _recognizedTexts;
  late final List<Uint8List> _previews;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.fields.displayName);
    _strength = TextEditingController(text: widget.fields.strength);
    _form = TextEditingController(text: widget.fields.pharmaceuticalForm);
    _presentation = TextEditingController(text: widget.fields.presentation);
    _substance = TextEditingController(text: widget.fields.activeSubstance);
    _holder = TextEditingController(text: widget.fields.holder);
    _recognizedTexts = [
      if (widget.recognizedText.isNotEmpty) widget.recognizedText,
    ];
    _previews = [if (widget.previewBytes case final bytes?) bytes];
    _photoCount =
        widget.previewBytes != null || widget.recognizedText.isNotEmpty ? 1 : 0;
  }

  void _fillIfEmpty(TextEditingController controller, String value) {
    if (controller.text.trim().isEmpty && value.trim().isNotEmpty) {
      controller.text = value;
    }
  }

  Future<void> _addPhoto() async {
    if (_addingPhoto || _photoCount >= 3) {
      return;
    }
    setState(() {
      _addingPhoto = true;
      _photoProgress = 'A aguardar fotografia…';
    });
    try {
      final capture = await widget.onAddPhoto((status) {
        if (mounted) setState(() => _photoProgress = status);
      });
      if (!mounted || capture == null) return;
      _fillIfEmpty(_name, capture.fields.displayName);
      _fillIfEmpty(_strength, capture.fields.strength);
      _fillIfEmpty(_form, capture.fields.pharmaceuticalForm);
      _fillIfEmpty(_presentation, capture.fields.presentation);
      _fillIfEmpty(_substance, capture.fields.activeSubstance);
      _fillIfEmpty(_holder, capture.fields.holder);
      setState(() {
        _photoCount += 1;
        if (capture.text.isNotEmpty) _recognizedTexts.add(capture.text);
        if (capture.previewBytes != null) _previews.add(capture.previewBytes!);
      });
    } catch (_) {
      // Cancelled OCR has no user-visible failure and must not alter fields.
    } finally {
      if (mounted) setState(() => _addingPhoto = false);
    }
  }

  @override
  void dispose() {
    if (_addingPhoto) {
      unawaited(widget.onCancelPhoto());
    }
    _name.dispose();
    _strength.dispose();
    _form.dispose();
    _presentation.dispose();
    _substance.dispose();
    _holder.dispose();
    super.dispose();
  }

  void _save() {
    if (_name.text.trim().isEmpty) {
      setState(() => _nameHasError = true);
      return;
    }
    Navigator.pop(
      context,
      _ConfirmedPhotoFields(
        displayName: _name.text,
        strength: _strength.text,
        pharmaceuticalForm: _form.text,
        presentation: _presentation.text,
        activeSubstance: _substance.text,
        holder: _holder.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Confirmar texto da caixa'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_previews.isNotEmpty)
                SizedBox(
                  height: context.s(112),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _previews.length,
                    separatorBuilder: (_, _) => SizedBox(width: context.s(8)),
                    itemBuilder: (context, index) => ClipRRect(
                      borderRadius: BorderRadius.circular(context.s(12)),
                      child: Image.memory(
                        _previews[index],
                        width: context.s(132),
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Texto reconhecido'),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: context.s(12)),
                      child: _recognizedTexts.isNotEmpty
                          ? SelectableText(_recognizedTexts.join('\n\n'))
                          : const Text('Nenhum texto reconhecido.'),
                    ),
                  ),
                ],
              ),
              for (final item in [
                ('Nome', _name),
                ('Dosagem', _strength),
                ('Forma', _form),
                ('Apresentação', _presentation),
                ('Substância ativa', _substance),
                ('Titular', _holder),
              ])
                TextField(
                  controller: item.$2,
                  onChanged: item.$2 == _name && _nameHasError
                      ? (_) => setState(
                          () => _nameHasError = _name.text.trim().isEmpty,
                        )
                      : null,
                  decoration: InputDecoration(
                    labelText: item.$1,
                    errorText: item.$2 == _name && _nameHasError
                        ? 'O nome é obrigatório.'
                        : null,
                  ),
                ),
              if (_addingPhoto) ...[
                const LinearProgressIndicator(),
                SizedBox(height: context.s(8)),
                Text(_photoProgress),
                TextButton(
                  onPressed: widget.onCancelPhoto,
                  child: const Text('Cancelar fotografia'),
                ),
              ] else if (_photoCount < 3)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _addPhoto,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: Text(
                      context.trFormat(r'Adicionar outra foto ($current/3)', {
                        'current': _photoCount,
                      }),
                    ),
                  ),
                )
              else
                Text(
                  'Limite de 3 fotos atingido.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              SizedBox(height: context.s(8)),
              Text(
                'Confirme apenas o que está visível nesta face da caixa.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(onPressed: _save, child: const Text('Guardar')),
      ],
    );
  }
}

class _MedicationImage extends StatelessWidget {
  const _MedicationImage({required this.imageUrl, required this.displayName});

  final String? imageUrl;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final hasImage = imageUrl != null && imageUrl!.isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(context.s(14)),
      child: Container(
        height: context.s(148),
        width: double.infinity,
        color: AppPalette.surfaceMuted,
        child: hasImage
            ? Image.network(
                imageUrl!,
                fit: BoxFit.cover,
                loadingBuilder: (context, child, progress) {
                  if (progress == null) {
                    return child;
                  }
                  return const Center(child: CircularProgressIndicator());
                },
                errorBuilder: (context, error, stackTrace) {
                  return _ImagePlaceholder(label: displayName);
                },
              )
            : _ImagePlaceholder(label: displayName),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.photo_outlined,
            size: context.s(38),
            color: AppPalette.textMuted,
          ),
          SizedBox(height: context.s(10)),
          Text(
            'Imagem indisponível',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          SizedBox(height: context.s(4)),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

String _when(DateTime time) {
  final t = time.toLocal();
  return '${_two(t.day)}/${_two(t.month)} ${_two(t.hour)}:${_two(t.minute)}';
}

String _readSummary(ScanEvent event) {
  final parts = <String>[
    if (event.lot != null && event.lot!.isNotEmpty) 'Lote ${event.lot}',
    if (event.expiry != null)
      'Val. ${_two(event.expiry!.month)}/${event.expiry!.year}',
    if (event.serialNumber != null && event.serialNumber!.isNotEmpty)
      'SN ${event.serialNumber}',
  ];
  return parts.isEmpty ? 'Código de barras' : parts.join(' · ');
}

class _CodeChip extends StatelessWidget {
  const _CodeChip({
    super.key,
    required this.label,
    required this.value,
    this.onTap,
  });

  final String label;
  final String value;

  /// Toque para mudar (com um lápis ao lado); null = só mostra.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chip = Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.s(12),
        vertical: context.s(7),
      ),
      decoration: BoxDecoration(
        color: AppPalette.surfaceMuted,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppPalette.textSecondary,
            ),
          ),
          SizedBox(width: context.s(8)),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (onTap != null) ...[
            SizedBox(width: context.s(6)),
            Icon(Icons.edit_rounded, size: 16, color: AppPalette.textSecondary),
          ],
        ],
      ),
    );
    if (onTap == null) return chip;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: chip,
    );
  }
}

/// Rótulo pequeno por cima, valor legível por baixo.
class _FieldLine extends StatelessWidget {
  const _FieldLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: context.s(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppPalette.textSecondary,
            ),
          ),
          SizedBox(height: context.s(2)),
          Text(value, style: theme.textTheme.bodyLarge),
        ],
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.event,
    required this.snapshot,
    required this.onDelete,
    required this.onOpen,
    this.anchorDelete = false,
  });

  final ScanEvent event;
  final ScanSnapshot? snapshot;
  final bool anchorDelete;
  final VoidCallback? onDelete;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final deleted = event.isDeleted;
    final muted = deleted
        ? TextStyle(
            decoration: TextDecoration.lineThrough,
            color: AppPalette.textMuted,
          )
        : null;
    final jpeg = snapshot?.jpeg;
    final deleteButton = IconButton(
      tooltip: 'Apagar leitura',
      onPressed: onDelete,
      icon: const Icon(Icons.delete_outline),
    );
    return ListTile(
      onTap: onOpen,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(context.s(8)),
        child: SizedBox.square(
          dimension: context.s(48),
          child: jpeg != null && jpeg.isNotEmpty
              ? Image.memory(
                  Uint8List.fromList(jpeg),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                )
              : ColoredBox(
                  color: AppPalette.surfaceMuted,
                  child: Icon(
                    event.serialNumber != null
                        ? Icons.qr_code_2_rounded
                        : Icons.barcode_reader,
                    color: AppPalette.textSecondary,
                  ),
                ),
        ),
      ),
      title: Text(
        deleted
            ? '${_when(event.createdAt)} · apagada'
            : _when(event.createdAt),
        style: theme.textTheme.titleSmall?.merge(muted),
      ),
      subtitle: Text(
        [
          _readSummary(event),
          if (snapshot != null && snapshot!.seenWith.isNotEmpty)
            'Junto: ${snapshot!.seenWith}',
        ].join('\n'),
        style: theme.textTheme.bodySmall?.merge(muted),
      ),
      isThreeLine: snapshot != null && snapshot!.seenWith.isNotEmpty,
      trailing: anchorDelete
          ? TourTargetAnchor(
              targetId: AppTourTargetId.productDetailDeleteAction,
              child: deleteButton,
            )
          : deleteButton,
    );
  }
}

/// Tudo o que se sabe de uma leitura: foto, códigos à vista e o código lido.
class _ReadDetailsSheet extends StatelessWidget {
  const _ReadDetailsSheet({required this.event, required this.snapshot});

  final ScanEvent event;
  final ScanSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final jpeg = snapshot?.jpeg;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          context.s(20),
          0,
          context.s(20),
          context.s(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Leitura de ${_when(event.createdAt)}',
              style: theme.textTheme.titleLarge,
            ),
            SizedBox(height: context.s(12)),
            if (jpeg != null && jpeg.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(context.s(12)),
                child: Image.memory(
                  Uint8List.fromList(jpeg),
                  fit: BoxFit.contain,
                ),
              )
            else
              Text(
                'Sem foto. Para guardar uma foto de cada leitura, ligue '
                'a opção nas Definições › Leitor.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppPalette.textSecondary,
                ),
              ),
            SizedBox(height: context.s(16)),
            ReadCodeCard(
              productCode: event.productCode,
              dataMatrixRaw: isGs1DataMatrixRaw(event.raw) ? event.raw : null,
            ),
            SizedBox(height: context.s(16)),
            _FieldLine(label: 'Leitura', value: _readSummary(event)),
            if (snapshot != null && snapshot!.seenWith.isNotEmpty)
              _FieldLine(
                label: 'Outros códigos à vista',
                value: snapshot!.seenWith,
              ),
            Text(
              'Código lido',
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppPalette.textSecondary,
              ),
            ),
            SizedBox(height: context.s(2)),
            SelectableText(
              event.raw.replaceAll('\u001d', ' ⟨GS⟩ '),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}
