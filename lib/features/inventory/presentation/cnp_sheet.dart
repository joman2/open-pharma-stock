// SPDX-License-Identifier: GPL-3.0-or-later
//
// Gaveta "Este código não é o CNP": o código de barras lido é o EAN do
// fabricante; pede-se o CNP (7 dígitos) impresso na caixa, à mão ou por
// foto. Só aparece uma vez por produto: a ligação fica guardada.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/ui/motion.dart';
import '../../../export/cnp_links.dart';
import '../../../export/inventory_exporter.dart';
import '../../../l10n/localized_text.dart';
import '../../medication_catalog/photo/box_ocr_service.dart';

/// Leitura de fotos disponível nesta build (web com OCR ligado).
bool get cnpPhotoAvailable =>
    kIsWeb && const bool.fromEnvironment('ENABLE_BOX_OCR');

/// Devolve o CNP escrito (7 dígitos) ou null se a pessoa escolheu "Agora não".
Future<String?> askCnp(
  BuildContext context, {
  required String name,
  required String productCode,
  String? progress,
}) {
  return showAppBottomSheet<String>(
    context: context,
    backgroundColor: Theme.of(context).cardColor,
    isScrollControlled: true,
    builder: (context) =>
        CnpSheet(name: name, productCode: productCode, progress: progress),
  );
}

class CnpSheet extends StatefulWidget {
  const CnpSheet({
    super.key,
    required this.name,
    required this.productCode,
    this.progress,
    this.ocr,
  });

  final String name;
  final String productCode;

  /// Ex.: "2 de 3" quando se pedem vários seguidos na exportação.
  final String? progress;
  final BoxOcrService? ocr;

  @override
  State<CnpSheet> createState() => _CnpSheetState();
}

class _CnpSheetState extends State<CnpSheet> {
  final _controller = TextEditingController();
  BoxOcrService? _ocr;
  bool _readingPhoto = false;
  String _photoMessage = '';

  bool get _valid => CnpLinks.isValidCnp(_controller.text);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    unawaited(_ocr?.cancel());
    _controller.dispose();
    super.dispose();
  }

  Future<void> _readFromPhoto() async {
    final ocr = _ocr ??= widget.ocr ?? createBoxOcrService();
    setState(() {
      _readingPhoto = true;
      _photoMessage = 'A ler a foto…';
    });
    String? cnp;
    try {
      final raw = await ocr.pickAndRecognize().timeout(
        const Duration(seconds: 60),
      );
      final text = (jsonDecode(raw) as Map<String, dynamic>)['text'];
      cnp = CnpLinks.fromPhotoText(text is String ? text : '');
    } catch (_) {
      cnp = null;
    }
    if (!mounted) return;
    setState(() {
      _readingPhoto = false;
      _photoMessage = cnp == null
          ? 'Não encontrei o CNP na foto. Escreva-o.'
          : 'CNP lido na foto. Confirme.';
      if (cnp != null) _controller.text = cnp;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final barcode =
        InventoryExporter.gtinForDisplay(widget.productCode) ??
        widget.productCode;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.s(20),
          0,
          context.s(20),
          context.s(20) + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.progress != null)
              Text(widget.progress!, style: theme.textTheme.labelMedium),
            Text(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: context.s(6)),
            Text('Este código não é o CNP', style: theme.textTheme.titleLarge),
            SizedBox(height: context.s(6)),
            Text(
              'O código de barras $barcode é do fabricante. Escreva o CNP '
              '(7 dígitos) que está na caixa. Só se pede uma vez.',
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: context.s(16)),
            TextField(
              key: const Key('cnp-field'),
              controller: _controller,
              autofocus: !cnpPhotoAvailable,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(7),
              ],
              style: theme.textTheme.headlineSmall?.copyWith(
                letterSpacing: 2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: const InputDecoration(
                labelText: 'CNP',
                hintText: '7 dígitos',
              ),
              onSubmitted: (_) {
                if (_valid) Navigator.of(context).pop(_controller.text);
              },
            ),
            if (cnpPhotoAvailable || widget.ocr != null) ...[
              SizedBox(height: context.s(10)),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: _readingPhoto ? null : _readFromPhoto,
                icon: _readingPhoto
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.photo_camera_outlined),
                label: const Text('Ler da foto', maxLines: 1),
              ),
              if (_photoMessage.isNotEmpty) ...[
                SizedBox(height: context.s(6)),
                Text(
                  _photoMessage,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
            SizedBox(height: context.s(16)),
            Pressable(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: _valid
                    ? () => Navigator.of(context).pop(_controller.text)
                    : null,
                icon: const Icon(Icons.check_rounded),
                label: const Text('Guardar CNP', maxLines: 1),
              ),
            ),
            SizedBox(height: context.s(6)),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Agora não', maxLines: 1),
            ),
          ],
        ),
      ),
    );
  }
}
