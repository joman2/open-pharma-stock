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

/// Como se saiu do ecrã "Faltam CNP".
enum MissingCnpExit {
  /// Voltar atrás sem exportar.
  back,

  /// Exportar já (com os que ficaram sem CNP de fora, se houver).
  export,
}

Future<MissingCnpExit?> showMissingCnpPage(
  BuildContext context, {
  required List<MissingCnpProduct> products,
  required CnpLinks links,
  bool canExport = false,
}) {
  return Navigator.of(context).push<MissingCnpExit>(
    MaterialPageRoute(
      builder: (_) => MissingCnpPage(
        products: products,
        links: links,
        canExport: canExport,
      ),
    ),
  );
}

enum _View { oneByOne, all }

class MissingCnpPage extends StatefulWidget {
  const MissingCnpPage({
    super.key,
    required this.products,
    required this.links,
    this.canExport = false,
  });

  final List<MissingCnpProduct> products;
  final CnpLinks links;

  /// Aberto a partir da exportação: no fim mostra "Exportar".
  final bool canExport;

  @override
  State<MissingCnpPage> createState() => _MissingCnpPageState();
}

class _MissingCnpPageState extends State<MissingCnpPage> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  _View _view = _View.oneByOne;
  int _index = 0;

  /// Depois do último produto: resumo (e "Exportar").
  bool get _atEnd => _index >= widget.products.length;

  MissingCnpProduct? get _current => _atEnd ? null : widget.products[_index];

  String? _cnpOf(MissingCnpProduct product) =>
      widget.links.cnpFor(product.productCode);

  List<MissingCnpProduct> get _stillMissing => [
    for (final product in widget.products)
      if (_cnpOf(product) == null) product,
  ];

  @override
  void initState() {
    super.initState();
    _field.addListener(() => setState(() {}));
    _showIndex(0);
  }

  @override
  void dispose() {
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Mostra o produto [index] com o CNP que já tiver (para corrigir).
  void _showIndex(int index) {
    _index = index.clamp(0, widget.products.length);
    final current = _current;
    _field.text = current == null ? '' : (_cnpOf(current) ?? '');
    _field.selection = TextSelection.collapsed(offset: _field.text.length);
    if (current != null) {
      // Teclado sempre aberto: ler, escrever, Enter.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _view == _View.oneByOne) _focus.requestFocus();
      });
    }
  }

  Future<void> _saveAndNext() async {
    final current = _current;
    if (current == null || !CnpLinks.isValidCnp(_field.text)) return;
    await widget.links.link(current.productCode, _field.text);
    if (!mounted) return;
    setState(() => _showIndex(_index + 1));
  }

  void _skip() => setState(() => _showIndex(_index + 1));

  void _previous() {
    if (_index == 0) return;
    setState(() => _showIndex(_index - 1));
  }

  void _exit(MissingCnpExit result) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final missing = _stillMissing.length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit(MissingCnpExit.back);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Voltar',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => _exit(MissingCnpExit.back),
          ),
          title: Text(
            missing == 0
                ? 'CNP completos'
                : missing == 1
                ? 'Falta 1 CNP'
                : 'Faltam $missing CNP',
          ),
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!(_typing(context) && _view == _View.oneByOne))
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.s(20),
                    context.s(4),
                    context.s(20),
                    context.s(8),
                  ),
                  child: SegmentedButton<_View>(
                    key: const Key('missing-cnp-view'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _View.oneByOne,
                        label: Text('Um a um'),
                      ),
                      ButtonSegment(value: _View.all, label: Text('Todos')),
                    ],
                    selected: {_view},
                    onSelectionChanged: (value) => setState(() {
                      _view = value.first;
                      if (_view == _View.oneByOne) {
                        _showIndex(_index);
                      } else {
                        FocusManager.instance.primaryFocus?.unfocus();
                      }
                    }),
                  ),
                ),
              Expanded(
                child: _view == _View.all
                    ? _allView(theme)
                    : _atEnd
                    ? _endView(theme, missing)
                    : _oneView(theme, _current!),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _allView(ThemeData theme) {
    final missing = _stillMissing;
    if (missing.isEmpty) return _endView(theme, 0);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        context.s(20),
        0,
        context.s(20),
        context.s(24),
      ),
      children: [
        MissingCnpList(
          products: missing,
          links: widget.links,
          onSaved: () => setState(() {}),
          showHeader: false,
        ),
        if (widget.canExport) ...[
          SizedBox(height: context.s(8)),
          _exportButton(missing.length),
        ],
      ],
    );
  }

  /// Teclado aberto: o ecrã passa a compacto, com o código por cima do
  /// campo, para ler no balcão e escrever sem fechar o teclado.
  bool _typing(BuildContext context) =>
      MediaQuery.viewInsetsOf(context).bottom > 80;

  Widget _cnpField(ThemeData theme, {bool compact = false}) {
    return TextField(
      key: const Key('missing-cnp-field'),
      controller: _field,
      focusNode: _focus,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.next,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(7),
      ],
      style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 2),
      decoration: InputDecoration(
        labelText: 'CNP',
        hintText: '7 dígitos',
        isDense: compact,
        helperText: compact ? null : 'Enter guarda e passa ao seguinte',
      ),
      onSubmitted: (_) {
        if (CnpLinks.isValidCnp(_field.text)) {
          _saveAndNext();
        } else {
          _focus.requestFocus();
        }
      },
    );
  }

  /// Um só layout (o campo nunca é recriado, o teclado não fecha): com o
  /// teclado aberto o código encolhe e fica por cima do campo, e saem o
  /// botão grande (o Enter faz o mesmo) e os pormenores.
  Widget _oneView(ThemeData theme, MissingCnpProduct current) {
    final saved = _cnpOf(current);
    final typing = _typing(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.s(typing ? 16 : 20),
        0,
        context.s(typing ? 16 : 20),
        context.s(typing ? 4 : 16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            typing
                ? '${_index + 1} de ${widget.products.length} · '
                      '${current.name ?? 'Produto sem nome'}'
                : '${_index + 1} de ${widget.products.length}'
                      '${saved != null ? ' · já tem CNP' : ''}',
            key: const Key('missing-cnp-progress'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge,
          ),
          if (!typing) ...[
            SizedBox(height: context.s(4)),
            Text(
              current.name ?? 'Produto sem nome',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: context.s(2)),
            Text(
              [
                current.quantity == 1
                    ? '1 caixa'
                    : '${current.quantity} caixas',
                if (current.lot != null && current.lot!.isNotEmpty)
                  'Lote ${current.lot}',
                if (current.expiry != null) 'Val. ${_month(current.expiry!)}',
              ].join(' · '),
              style: theme.textTheme.bodyMedium,
            ),
          ],
          SizedBox(height: context.s(typing ? 6 : 12)),
          Expanded(
            key: const Key('missing-cnp-code-area'),
            child: SingleChildScrollView(
              child: ReadCodeCard(
                key: ValueKey(current.productCode),
                productCode: current.productCode,
                dataMatrixRaw: current.dataMatrixRaw,
                compact: typing,
              ),
            ),
          ),
          SizedBox(height: context.s(typing ? 6 : 10)),
          _cnpField(theme, compact: typing),
          if (!typing) ...[
            SizedBox(height: context.s(12)),
            Pressable(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: CnpLinks.isValidCnp(_field.text)
                    ? _saveAndNext
                    : null,
                icon: const Icon(Icons.check_rounded),
                label: const Text('Guardar e seguinte', maxLines: 1),
              ),
            ),
          ],
          SizedBox(height: context.s(typing ? 2 : 8)),
          Row(
            key: const Key('missing-cnp-nav'),
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: _index > 0 ? _previous : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                  label: const Text('Anterior', maxLines: 1),
                ),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: _skip,
                  icon: const Icon(Icons.chevron_right_rounded),
                  label: const Text('Saltar', maxLines: 1),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _endView(ThemeData theme, int missing) {
    return ListView(
      padding: EdgeInsets.all(context.s(24)),
      children: [
        Icon(
          missing == 0
              ? Icons.check_circle_rounded
              : Icons.info_outline_rounded,
          size: 56,
          color: missing == 0
              ? theme.colorScheme.primary
              : context.palette.warningText,
        ),
        SizedBox(height: context.s(12)),
        Text(
          missing == 0
              ? 'Já não falta nenhum CNP'
              : missing == 1
              ? 'Falta 1 CNP'
              : 'Faltam $missing CNP',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        if (missing > 0) ...[
          SizedBox(height: context.s(6)),
          Text(
            'Os que o Sifarma não conhece: procure pela caixa, pelo nome.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ],
        SizedBox(height: context.s(20)),
        if (widget.canExport) _exportButton(missing),
        if (missing > 0) ...[
          SizedBox(height: context.s(10)),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: () => setState(() {
              final first = widget.products.indexWhere(
                (p) => _cnpOf(p) == null,
              );
              _showIndex(first < 0 ? 0 : first);
            }),
            child: const Text('Rever os que faltam'),
          ),
        ],
        if (!widget.canExport) ...[
          SizedBox(height: context.s(10)),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: () => _exit(MissingCnpExit.back),
            child: const Text('Voltar'),
          ),
        ],
      ],
    );
  }

  Widget _exportButton(int missing) {
    return Pressable(
      child: FilledButton.icon(
        key: const Key('missing-cnp-export'),
        style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
        onPressed: () => _exit(MissingCnpExit.export),
        icon: const Icon(Icons.ios_share_rounded),
        label: Text(
          missing == 0
              ? 'Exportar'
              : missing == 1
              ? 'Exportar sem o que falta'
              : 'Exportar sem os $missing que faltam',
          maxLines: 1,
        ),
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
    this.showHeader = true,
  });

  final List<MissingCnpProduct> products;
  final CnpLinks links;
  final VoidCallback onSaved;

  /// Título e explicação por cima (no fim da lista do inventário).
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const Key('missing-cnp-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader) ...[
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
        ],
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
