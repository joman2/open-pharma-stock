// SPDX-License-Identifier: GPL-3.0-or-later
//
// "Faltam CNP": um produto de cada vez, com o código tal como foi lido na
// caixa (DataMatrix ou código de barras) desenhado em grande. No balcão,
// o leitor do Sifarma lê o código no ecrã do telemóvel e mostra o produto
// e o CNP; escreve-se aqui e passa-se ao seguinte. Os que o Sifarma não
// conhecer ficam para procurar pela caixa ("Saltar").

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/ui/motion.dart';
import '../../../export/cnp_links.dart';
import '../../../export/inventory_exporter.dart';
import '../../../l10n/localized_text.dart';
import '../domain/models.dart';
import 'read_code_card.dart';

/// Um produto sem CNP e o que se sabe dele para o encontrar.
class MissingCnpProduct {
  const MissingCnpProduct({
    required this.productCode,
    required this.name,
    required this.quantity,
    required this.raw,
    this.dataMatrixRaw,
    this.lot,
    this.expiry,
  });

  final String productCode;

  /// Nome do catálogo, ou null se não for conhecido.
  final String? name;
  final int quantity;

  /// Leitura tal como veio da caixa (o último registo deste produto).
  final String raw;

  /// DataMatrix mais recente deste produto, se alguma vez foi lido por ele.
  final String? dataMatrixRaw;
  final String? lot;
  final DateTime? expiry;

  /// Lido pelo DataMatrix (GS1 com AI 01 e mais dados) e não pelo EAN.
  bool get isDataMatrix => dataMatrixRaw != null;

  /// EAN/GTIN para mostrar e para o código de barras.
  String get barcode =>
      InventoryExporter.gtinForDisplay(productCode) ?? productCode;

  /// Junta, por produto, a última leitura e o lote/validade conhecidos.
  static List<MissingCnpProduct> fromEvents({
    required Iterable<String> productCodes,
    required Iterable<ScanEvent> events,
    required Map<String, int> quantities,
    required String? Function(String productCode) nameOf,
  }) {
    final latest = <String, ScanEvent>{};
    final dataMatrix = <String, ScanEvent>{};
    for (final event in events) {
      if (event.isDeleted) continue;
      final previous = latest[event.productCode];
      if (previous == null || !event.createdAt.isBefore(previous.createdAt)) {
        latest[event.productCode] = event;
      }
      if (isGs1DataMatrixRaw(event.raw)) {
        final seen = dataMatrix[event.productCode];
        if (seen == null || !event.createdAt.isBefore(seen.createdAt)) {
          dataMatrix[event.productCode] = event;
        }
      }
    }
    return [
      for (final code in productCodes)
        MissingCnpProduct(
          productCode: code,
          name: nameOf(code),
          quantity: quantities[code] ?? 0,
          raw: latest[code]?.raw ?? code,
          dataMatrixRaw: dataMatrix[code]?.raw,
          lot: latest[code]?.lot,
          expiry: latest[code]?.expiry,
        ),
    ];
  }
}

/// Devolve quantos CNP foram escritos.
Future<int?> showMissingCnpPage(
  BuildContext context, {
  required List<MissingCnpProduct> products,
  required CnpLinks links,
}) {
  return Navigator.of(context).push<int>(
    MaterialPageRoute(
      builder: (_) => MissingCnpPage(products: products, links: links),
    ),
  );
}

class MissingCnpPage extends StatefulWidget {
  const MissingCnpPage({
    super.key,
    required this.products,
    required this.links,
  });

  final List<MissingCnpProduct> products;
  final CnpLinks links;

  @override
  State<MissingCnpPage> createState() => _MissingCnpPageState();
}

class _MissingCnpPageState extends State<MissingCnpPage> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  late final List<MissingCnpProduct> _queue = [...widget.products];
  final _skipped = <MissingCnpProduct>[];
  int _written = 0;

  MissingCnpProduct? get _current => _queue.isEmpty ? null : _queue.first;

  @override
  void initState() {
    super.initState();
    _field.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _next() {
    setState(() {
      _queue.removeAt(0);
      _field.clear();
      // Fim da volta: os saltados voltam ao fim, para a gaveta.
      if (_queue.isEmpty && _skipped.isNotEmpty) {
        _queue.addAll(_skipped);
        _skipped.clear();
        _round += 1;
      }
    });
  }

  int _round = 1;

  Future<void> _save() async {
    final current = _current;
    if (current == null || !CnpLinks.isValidCnp(_field.text)) return;
    await widget.links.link(current.productCode, _field.text);
    _written += 1;
    _next();
  }

  void _skip() {
    final current = _current;
    if (current == null) return;
    _skipped.add(current);
    _next();
  }

  void _finish() {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(_written);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = _current;
    final left = _queue.length + _skipped.length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Voltar',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _finish,
          ),
          title: Text(
            current == null
                ? 'CNP completos'
                : left == 1
                ? 'Falta 1 CNP'
                : 'Faltam $left CNP',
          ),
        ),
        body: SafeArea(
          child: current == null
              ? _done(theme)
              : ListView(
                  padding: EdgeInsets.fromLTRB(
                    context.s(20),
                    context.s(4),
                    context.s(20),
                    context.s(24),
                  ),
                  children: [
                    if (_round > 1)
                      Padding(
                        padding: EdgeInsets.only(bottom: context.s(10)),
                        child: Text(
                          'Estes o Sifarma não conheceu: leia a caixa e '
                          'procure-a pelo nome.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    Text(
                      current.name ?? 'Produto sem nome',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: context.s(4)),
                    Text(
                      [
                        current.quantity == 1
                            ? '1 caixa'
                            : '${current.quantity} caixas',
                        if (current.lot != null && current.lot!.isNotEmpty)
                          'Lote ${current.lot}',
                        if (current.expiry != null)
                          'Val. ${_month(current.expiry!)}',
                      ].join(' · '),
                      style: theme.textTheme.bodyMedium,
                    ),
                    SizedBox(height: context.s(14)),
                    ReadCodeCard(
                      key: ValueKey(current.productCode),
                      productCode: current.productCode,
                      dataMatrixRaw: current.dataMatrixRaw,
                    ),
                    SizedBox(height: context.s(10)),
                    Text(
                      'Leia este código com o leitor do Sifarma e escreva o '
                      'CNP que aparecer.',
                      style: theme.textTheme.bodyMedium,
                    ),
                    SizedBox(height: context.s(12)),
                    TextField(
                      key: const Key('missing-cnp-field'),
                      controller: _field,
                      focusNode: _focus,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(7),
                      ],
                      style: theme.textTheme.headlineSmall?.copyWith(
                        letterSpacing: 2,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'CNP',
                        hintText: '7 dígitos',
                      ),
                      onSubmitted: (_) => _save(),
                    ),
                    SizedBox(height: context.s(14)),
                    Pressable(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 56),
                        ),
                        onPressed: CnpLinks.isValidCnp(_field.text)
                            ? _save
                            : null,
                        icon: const Icon(Icons.check_rounded),
                        label: Text(
                          left > 1 ? 'Guardar e seguinte' : 'Guardar',
                          maxLines: 1,
                        ),
                      ),
                    ),
                    SizedBox(height: context.s(8)),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 52),
                      ),
                      onPressed: left > 1 ? _skip : _finish,
                      icon: Icon(
                        left > 1
                            ? Icons.skip_next_rounded
                            : Icons.close_rounded,
                      ),
                      label: Text(
                        left > 1 ? 'O Sifarma não conhece · Saltar' : 'Sair',
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _done(ThemeData theme) {
    return Padding(
      padding: EdgeInsets.all(context.s(24)),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.check_circle_rounded,
            size: 64,
            color: theme.colorScheme.primary,
          ),
          SizedBox(height: context.s(12)),
          Text(
            'Já não falta nenhum CNP',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge,
          ),
          SizedBox(height: context.s(20)),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: _finish,
            child: const Text('Voltar'),
          ),
        ],
      ),
    );
  }

  static String _month(DateTime date) =>
      '${date.month.toString().padLeft(2, '0')}/${date.year}';
}

/// Fim da lista do inventário: todos os produtos sem CNP, cada um com o
/// código da caixa desenhado (DataMatrix primeiro, se houver) e o campo do
/// CNP ao lado. Escreve-se um a um sem abrir nenhuma página.
class MissingCnpList extends StatelessWidget {
  const MissingCnpList({
    super.key,
    required this.products,
    required this.links,
    required this.onSaved,
  });

  final List<MissingCnpProduct> products;
  final CnpLinks links;
  final VoidCallback onSaved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('missing-cnp-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: context.s(18)),
        Text(
          products.length == 1
              ? 'Falta 1 CNP'
              : 'Faltam ${products.length} CNP',
          style: theme.textTheme.titleMedium,
        ),
        SizedBox(height: context.s(2)),
        Text(
          'Sem CNP não entram no ficheiro do Sifarma. Leia o código com o '
          'leitor do Sifarma e escreva o CNP.',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: context.s(10)),
        for (final product in products)
          _MissingCnpRow(
            key: ValueKey('missing-${product.productCode}'),
            product: product,
            links: links,
            onSaved: onSaved,
          ),
      ],
    );
  }
}

class _MissingCnpRow extends StatefulWidget {
  const _MissingCnpRow({
    super.key,
    required this.product,
    required this.links,
    required this.onSaved,
  });

  final MissingCnpProduct product;
  final CnpLinks links;
  final VoidCallback onSaved;

  @override
  State<_MissingCnpRow> createState() => _MissingCnpRowState();
}

class _MissingCnpRowState extends State<_MissingCnpRow> {
  final _field = TextEditingController();

  @override
  void initState() {
    super.initState();
    _field.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!CnpLinks.isValidCnp(_field.text)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await widget.links.link(widget.product.productCode, _field.text);
    widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final product = widget.product;
    final details = [
      product.quantity == 1 ? '1 caixa' : '${product.quantity} caixas',
      if (product.lot != null && product.lot!.isNotEmpty) 'Lote ${product.lot}',
      if (product.expiry != null)
        'Val. ${product.expiry!.month.toString().padLeft(2, '0')}/'
            '${product.expiry!.year}',
    ].join(' · ');
    return Card(
      margin: EdgeInsets.only(bottom: context.s(10)),
      child: Padding(
        padding: EdgeInsets.all(context.s(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              product.name ?? 'Produto sem nome',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            Text(details, style: theme.textTheme.bodySmall),
            SizedBox(height: context.s(10)),
            ReadCodeCard(
              productCode: product.productCode,
              dataMatrixRaw: product.dataMatrixRaw,
            ),
            SizedBox(height: context.s(10)),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    key: Key('missing-cnp-field-${product.productCode}'),
                    controller: _field,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(7),
                    ],
                    style: theme.textTheme.titleLarge?.copyWith(
                      letterSpacing: 2,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'CNP',
                      hintText: '7 dígitos',
                      isDense: true,
                    ),
                    onSubmitted: (_) => _save(),
                  ),
                ),
                SizedBox(width: context.s(10)),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: CnpLinks.isValidCnp(_field.text) ? _save : null,
                  child: const Text('Guardar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
