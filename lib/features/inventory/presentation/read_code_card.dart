// SPDX-License-Identifier: GPL-3.0-or-later
//
// O código da caixa redesenhado a partir do que foi lido (não é foto):
// DataMatrix GS1 com o mesmo conteúdo, ou o código de barras EAN. Serve
// para o leitor do balcão (Sifarma) ler no ecrã do telemóvel.

import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../export/inventory_exporter.dart';
import '../../../l10n/localized_text.dart';

/// DataMatrix GS1 (começa pelo AI 01 + GTIN e traz mais dados).
bool isGs1DataMatrixRaw(String raw) =>
    raw.length > 16 && RegExp(r'^01\d{14}').hasMatch(raw);

/// Codewords de um DataMatrix GS1 igual ao da caixa: FNC1 no início e o
/// texto lido (os separadores GS ficam como estão).
Uint8List gs1DataMatrixBytes(String raw) {
  final encoder = DataMatrixEncoder()
    ..fnc1()
    ..ascii(raw);
  return encoder.toBytes();
}

/// DataMatrix mais recente de um produto (ou null se só foi lido pelo
/// código de barras).
String? latestDataMatrixRaw(Iterable<String> rawsNewestFirst) {
  for (final raw in rawsNewestFirst) {
    if (isGs1DataMatrixRaw(raw)) return raw;
  }
  return null;
}

enum _CodeKind { dataMatrix, barcode }

/// Cartão branco com o código desenhado (o leitor precisa de fundo branco e
/// margem). Com DataMatrix mostra-o primeiro e deixa trocar para o código
/// de barras; só com código de barras abre logo nele.
class ReadCodeCard extends StatefulWidget {
  const ReadCodeCard({
    super.key,
    required this.productCode,
    this.dataMatrixRaw,
    this.compact = false,
  });

  /// Mais pequeno (ex.: com o teclado aberto), para caber por cima do campo.
  final bool compact;

  /// Código guardado do produto (GTIN-14, EAN ou CNP).
  final String productCode;

  /// Leitura DataMatrix GS1 tal como veio da caixa, se houver.
  final String? dataMatrixRaw;

  @override
  State<ReadCodeCard> createState() => _ReadCodeCardState();
}

class _ReadCodeCardState extends State<ReadCodeCard> {
  late _CodeKind _kind = widget.dataMatrixRaw != null
      ? _CodeKind.dataMatrix
      : _CodeKind.barcode;

  @override
  Widget build(BuildContext context) {
    final dataMatrixRaw = widget.dataMatrixRaw;
    final dataMatrix = dataMatrixRaw != null && _kind == _CodeKind.dataMatrix;
    final ean =
        InventoryExporter.gtinForDisplay(widget.productCode) ??
        widget.productCode;
    final linear = switch (ean.length) {
      13 => Barcode.ean13(),
      8 => Barcode.ean8(),
      12 => Barcode.upcA(),
      _ => Barcode.code128(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dataMatrixRaw != null) ...[
          SegmentedButton<_CodeKind>(
            key: const Key('read-code-kind'),
            showSelectedIcon: false,
            style: widget.compact
                ? const ButtonStyle(visualDensity: VisualDensity.compact)
                : null,
            segments: const [
              ButtonSegment(
                value: _CodeKind.dataMatrix,
                label: Text('DataMatrix'),
              ),
              ButtonSegment(
                value: _CodeKind.barcode,
                label: Text('Código de barras'),
              ),
            ],
            selected: {_kind},
            onSelectionChanged: (value) => setState(() => _kind = value.first),
          ),
          SizedBox(height: widget.compact ? 6 : 10),
        ],
        Container(
          padding: widget.compact
              ? const EdgeInsets.fromLTRB(16, 12, 16, 6)
              : const EdgeInsets.fromLTRB(24, 24, 24, 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              SizedBox(
                height: widget.compact
                    ? (dataMatrix ? 120 : 80)
                    : (dataMatrix ? 190 : 130),
                child: AspectRatio(
                  aspectRatio: dataMatrix ? 1 : 2.2,
                  child: CustomPaint(
                    key: Key(
                      dataMatrix ? 'read-code-datamatrix' : 'read-code-barcode',
                    ),
                    painter: _BarcodePainter(
                      dataMatrix
                          ? (w, h) => Barcode.dataMatrix().makeBytes(
                              gs1DataMatrixBytes(dataMatrixRaw),
                              width: w,
                              height: h,
                            )
                          : (w, h) => linear.make(ean, width: w, height: h),
                    ),
                  ),
                ),
              ),
              SizedBox(height: widget.compact ? 4 : 10),
              Text(
                ean,
                style: TextStyle(
                  color: Colors.black,
                  fontSize: widget.compact ? 16 : 20,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BarcodePainter extends CustomPainter {
  _BarcodePainter(this.build);

  final Iterable<BarcodeElement> Function(double width, double height) build;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;
    Iterable<BarcodeElement> elements;
    try {
      elements = build(size.width, size.height);
    } catch (_) {
      return;
    }
    for (final element in elements) {
      if (element is BarcodeBar && element.black) {
        canvas.drawRect(
          Rect.fromLTWH(
            element.left,
            element.top,
            element.width,
            element.height,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter oldDelegate) => true;
}
