import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/tour/app_tour_state.dart';
import '../../../app/tour/app_tour_targets.dart';
import '../../../app/tour/tour_help_button.dart';
import '../../../l10n/localized_text.dart';
import '../../medication_catalog/application/lookup_hints.dart';
import '../../medication_catalog/domain/medication_enrichment_service.dart';
import '../../medication_catalog/domain/models.dart';
import '../../medication_catalog/photo/box_ocr_service.dart';
import '../../medication_catalog/photo/box_photo_fields.dart';
import '../domain/inventory_repository.dart';
import '../domain/models.dart';

class ProductDetailPage extends StatefulWidget {
  const ProductDetailPage({
    super.key,
    required this.repository,
    required this.enrichmentService,
    required this.session,
    required this.item,
    this.boxOcrService,
  });

  final InventoryRepository repository;
  final MedicationEnrichmentService enrichmentService;
  final InventorySession session;
  final InventoryItem item;
  final BoxOcrService? boxOcrService;

  @override
  State<ProductDetailPage> createState() => _ProductDetailPageState();
}

class _ProductDetailPageState extends State<ProductDetailPage> {
  final List<ScanEvent> _events = [];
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
    if (!mounted) {
      return;
    }
    setState(() {
      _events
        ..clear()
        ..addAll(events);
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

  Future<void> _showRawDialog(String raw) async {
    return showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          title: const Text('RAW'),
          content: SelectableText(raw),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fechar'),
            ),
          ],
        );
      },
    );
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

  @override
  Widget build(BuildContext context) {
    final metadata = _resolution?.medication?.entry;
    final firstActiveEvent = _events
        .where((event) => !event.isDeleted)
        .firstOrNull;
    final photoAvailable =
        (kIsWeb && const bool.fromEnvironment('ENABLE_BOX_OCR')) ||
        widget.boxOcrService != null;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          cacheExtent: 2400,
          padding: EdgeInsets.fromLTRB(
            context.s(18),
            context.s(14),
            context.s(18),
            context.s(28),
          ),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back),
                ),
                SizedBox(width: context.s(8)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        metadata?.displayName ?? widget.item.productCode,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      SizedBox(height: context.s(3)),
                      Text(
                        context.trFormat(r'$codeType • $quantity unidades', {
                          'codeType': widget.item.codeType,
                          'quantity': widget.item.qty,
                        }),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const TourHelpButton(topic: AppTourTopic.productDetail),
              ],
            ),
            SizedBox(height: context.s(20)),
            if (photoAvailable && _photoIdentificationBusy)
              Card(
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
            else if (!_photoIdentificationBusy)
              TourTargetAnchor(
                targetId: AppTourTargetId.productDetailIdentifyActions,
                child: Row(
                  children: [
                    if (photoAvailable)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _identifyFromPhoto,
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('Fotografar caixa'),
                        ),
                      ),
                    if (photoAvailable) SizedBox(width: context.s(10)),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _openManualEntry,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Preencher dados'),
                      ),
                    ),
                  ],
                ),
              ),
            if (photoAvailable) SizedBox(height: context.s(16)),
            TourTargetAnchor(
              targetId: AppTourTargetId.productDetailMetadataCard,
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(context.s(16)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MedicationImage(
                        imageUrl: metadata?.imageUrl,
                        displayName:
                            metadata?.displayName ?? widget.item.productCode,
                      ),
                      SizedBox(height: context.s(16)),
                      Text(
                        'Metadados do medicamento',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      SizedBox(height: context.s(14)),
                      _MetadataLine(
                        label: 'Nome',
                        value: metadata?.displayName ?? widget.item.productCode,
                      ),
                      _MetadataLine(
                        label: 'Substância ativa',
                        value: metadata?.activeSubstance ?? 'Sem catálogo',
                      ),
                      _MetadataLine(
                        label: 'Dosagem',
                        value: metadata?.strength ?? 'Sem catálogo',
                      ),
                      _MetadataLine(
                        label: 'Forma farmacêutica',
                        value: metadata?.pharmaceuticalForm ?? 'Sem catálogo',
                      ),
                      _MetadataLine(
                        label: 'Apresentação',
                        value: metadata?.presentation ?? 'Sem catálogo',
                      ),
                      _MetadataLine(
                        label: 'Titular / laboratório',
                        value: metadata?.holder ?? 'Sem catálogo',
                      ),
                      _MetadataLine(
                        label: 'Fonte',
                        value: _sourceLabel(_resolution),
                      ),
                      _MetadataLine(
                        label: 'Código principal',
                        value: widget.item.productCode,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(height: context.s(16)),
            TourTargetAnchor(
              targetId: AppTourTargetId.productDetailExternalLinksRow,
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(context.s(16)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Links oficiais',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      SizedBox(height: context.s(14)),
                      _LinkRow(
                        label: 'Folheto informativo',
                        value: metadata?.leafletUrl,
                        onTap: () => _openUrl(metadata?.leafletUrl),
                      ),
                      _LinkRow(
                        label: 'RCM',
                        value: metadata?.rcmUrl,
                        onTap: () => _openUrl(metadata?.rcmUrl),
                      ),
                      _LinkRow(
                        label: 'Fonte',
                        value: metadata?.sourceUrl,
                        onTap: () => _openUrl(metadata?.sourceUrl),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(height: context.s(16)),
            Card(
              child: Padding(
                padding: EdgeInsets.all(context.s(16)),
                child: Row(
                  children: [
                    _Metric(label: 'Inventário', value: widget.session.name),
                    SizedBox(width: context.s(12)),
                    _Metric(label: 'Quantidade', value: '${widget.item.qty}'),
                  ],
                ),
              ),
            ),
            SizedBox(height: context.s(24)),
            Text('LEITURAS', style: Theme.of(context).textTheme.labelMedium),
            SizedBox(height: context.s(12)),
            if (_events.isEmpty)
              TourTargetAnchor(
                targetId: AppTourTargetId.productDetailTimelineList,
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(context.s(20)),
                    child: Column(
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: context.s(54),
                          color: AppPalette.textMuted,
                        ),
                        SizedBox(height: context.s(12)),
                        Text(
                          'Sem leituras para este produto',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              TourTargetAnchor(
                targetId: AppTourTargetId.productDetailTimelineList,
                child: Column(
                  children: _events.map((event) {
                    return Padding(
                      padding: EdgeInsets.only(bottom: context.s(12)),
                      child: _EventCard(
                        event: event,
                        // Só a primeira leitura ativa leva o alvo do tutorial
                        // (cada alvo só pode existir uma vez no ecrã).
                        anchorDelete: identical(event, firstActiveEvent),
                        onDelete: event.isDeleted
                            ? null
                            : () => _deleteEvent(event),
                        onShowRaw: () => _showRawDialog(event.raw),
                      ),
                    );
                  }).toList(),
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

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          SizedBox(height: context.s(6)),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    );
  }
}

class _MetadataLine extends StatelessWidget {
  const _MetadataLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: context.s(10)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: context.s(132),
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = value != null && value!.isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: context.s(10)),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(context.s(12)),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: context.s(8)),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Text(
                enabled ? 'Abrir' : 'Indisponível',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: enabled
                      ? AppPalette.textSecondary
                      : AppPalette.textMuted,
                ),
              ),
              SizedBox(width: context.s(6)),
              Icon(
                enabled ? Icons.open_in_new : Icons.remove,
                size: context.s(18),
                color: enabled
                    ? AppPalette.textSecondary
                    : AppPalette.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.event,
    required this.onDelete,
    required this.onShowRaw,
    this.anchorDelete = false,
  });

  final ScanEvent event;
  final bool anchorDelete;
  final VoidCallback? onDelete;
  final VoidCallback onShowRaw;

  @override
  Widget build(BuildContext context) {
    final style = event.isDeleted
        ? Theme.of(context).textTheme.bodyMedium?.copyWith(
            decoration: TextDecoration.lineThrough,
            color: AppPalette.textMuted,
          )
        : Theme.of(context).textTheme.bodyMedium;
    return Card(
      child: Padding(
        padding: EdgeInsets.all(context.s(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    event.serialNumber == null || event.serialNumber!.isEmpty
                        ? 'Sem número de série'
                        : context.trFormat(r'SN $serialNumber', {
                            'serialNumber': event.serialNumber,
                          }),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (anchorDelete)
                  TourTargetAnchor(
                    targetId: AppTourTargetId.productDetailDeleteAction,
                    child: IconButton(
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  )
                else
                  IconButton(
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            if (event.lot != null && event.lot!.isNotEmpty)
              Text(
                context.trFormat(r'Lote $lot', {'lot': event.lot}),
                style: style,
              ),
            if (event.expiry != null)
              Text(
                context.trFormat(r'Validade $expiry', {
                  'expiry':
                      '${event.expiry!.day.toString().padLeft(2, '0')}/${event.expiry!.month.toString().padLeft(2, '0')}/${event.expiry!.year}',
                }),
                style: style,
              ),
            Text(
              event.createdAt
                  .toLocal()
                  .toIso8601String()
                  .substring(0, 16)
                  .replaceFirst('T', ' '),
              style: style,
            ),
            SizedBox(height: context.s(10)),
            TextButton(onPressed: onShowRaw, child: const Text('Ver raw')),
          ],
        ),
      ),
    );
  }
}
