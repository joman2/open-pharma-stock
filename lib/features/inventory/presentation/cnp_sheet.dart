// SPDX-License-Identifier: GPL-3.0-or-later
//
// Gaveta "Este código não é o CNP": o código de barras lido é o EAN do
// fabricante; pede-se o CNP (7 dígitos) impresso na caixa. Só aparece uma
// vez por produto: a ligação fica guardada.

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/ui/motion.dart';
import '../../../export/cnp_links.dart';
import '../../../l10n/localized_text.dart';

/// Devolve o CNP escrito (7 dígitos), ou null se a pessoa desistir. Na
/// contagem ([counting]) desistir é "Não contar": sem CNP não conta.
Future<String?> askCnp(
  BuildContext context, {
  required String name,
  required String productCode,
  String? progress,
  String? foreignCountry,
  bool counting = false,
  Future<List<int>?>? photo,
  Rect? highlight,
  double photoAspect = 4 / 3,
}) {
  return showAppBottomSheet<String>(
    context: context,
    backgroundColor: Theme.of(context).cardColor,
    isScrollControlled: true,
    builder: (context) => CnpSheet(
      name: name,
      productCode: productCode,
      progress: progress,
      foreignCountry: foreignCountry,
      counting: counting,
      photo: photo,
      highlight: highlight,
      photoAspect: photoAspect,
    ),
  );
}

class CnpSheet extends StatefulWidget {
  const CnpSheet({
    super.key,
    required this.name,
    required this.productCode,
    this.progress,
    this.foreignCountry,
    this.counting = false,
    this.photo,
    this.highlight,
    this.photoAspect = 4 / 3,
  });

  /// Proporção da imagem da câmara (largura / altura).
  final double photoAspect;

  /// Imagem da câmara no momento da leitura (só em memória).
  final Future<List<int>?>? photo;

  /// Onde está o código na imagem (0 a 1), para o marcar.
  final Rect? highlight;

  /// Pedido na contagem: sem CNP a caixa não conta.
  final bool counting;

  final String name;
  final String productCode;

  /// Ex.: "2 de 3" quando se pedem vários seguidos na exportação.
  final String? progress;

  /// País do código nacional do DataMatrix (ex.: "Espanha"), se for de fora.
  final String? foreignCountry;

  @override
  State<CnpSheet> createState() => _CnpSheetState();
}

class _CnpSheetState extends State<CnpSheet> {
  final _controller = TextEditingController();

  bool get _valid => CnpLinks.isValidCnp(_controller.text);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  /// Fecha o teclado antes da gaveta, para não ficar o espaço dele.
  void _close([String? cnp]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(cnp);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.s(20),
          0,
          context.s(20),
          context.s(20) + MediaQuery.viewInsetsOf(context).bottom,
        ),
        // Com o teclado aberto desliza: o campo e os botões ficam sempre
        // por cima do teclado (reverse: o fundo é o que se vê).
        child: SingleChildScrollView(
          reverse: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.progress != null)
                Text(
                  widget.progress!,
                  key: const Key('cnp-progress'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (widget.photo != null)
                _CnpPhoto(
                  photo: widget.photo!,
                  highlight: widget.highlight,
                  aspect: widget.photoAspect,
                  height: MediaQuery.viewInsetsOf(context).bottom > 80
                      ? 90
                      : 170,
                ),
              Text(
                widget.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              SizedBox(height: context.s(6)),
              Text('Falta o CNP', style: theme.textTheme.titleLarge),
              SizedBox(height: context.s(6)),
              Text(
                widget.foreignCountry != null
                    ? 'DataMatrix de ${widget.foreignCountry}: sem CNP.'
                    : 'O código de barras não é o CNP.',
                style: theme.textTheme.bodyMedium,
              ),
              SizedBox(height: context.s(4)),
              Text(
                widget.counting
                    ? 'Escreva o CNP da caixa (7 dígitos). Sem CNP não conta.'
                    : 'Escreva o CNP da caixa (7 dígitos).',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: context.s(16)),
              TextField(
                key: const Key('cnp-field'),
                controller: _controller,
                // Com foto, vê-se a imagem primeiro: o teclado só abre ao
                // tocar no campo.
                autofocus: widget.photo == null,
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
                  if (_valid) _close(_controller.text);
                },
              ),
              SizedBox(height: context.s(16)),
              Pressable(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: _valid ? () => _close(_controller.text) : null,
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Guardar CNP', maxLines: 1),
                ),
              ),
              SizedBox(height: context.s(6)),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _close,
                child: Text(
                  widget.counting ? 'Não contar' : 'Cancelar',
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

/// Foto da câmara com o código em causa marcado. Pequena: só para saber de
/// que caixa se trata.
class _CnpPhoto extends StatelessWidget {
  const _CnpPhoto({
    required this.photo,
    this.highlight,
    this.height = 120,
    this.aspect = 4 / 3,
  });

  final Future<List<int>?> photo;
  final Rect? highlight;
  final double height;
  final double aspect;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<int>?>(
      future: photo,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.only(bottom: context.s(8), top: context.s(4)),
          // A foto inteira, com a proporção da câmara: a moldura fica
          // exatamente à volta do código de que se pede o CNP.
          child: Center(
            child: SizedBox(
              height: height,
              child: AspectRatio(
                aspectRatio: aspect,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        Uint8List.fromList(bytes),
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                      ),
                      if (highlight != null)
                        CustomPaint(painter: _HighlightPainter(highlight!)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HighlightPainter extends CustomPainter {
  _HighlightPainter(this.rect);

  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTRB(
      rect.left * size.width,
      rect.top * size.height,
      rect.right * size.width,
      rect.bottom * size.height,
    ).inflate(6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, const Radius.circular(6)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xFFFFD166),
    );
  }

  @override
  bool shouldRepaint(_HighlightPainter oldDelegate) => oldDelegate.rect != rect;
}
