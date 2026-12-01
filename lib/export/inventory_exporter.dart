import 'dart:convert';

import 'cnp_links.dart';
import 'file_profile.dart';

import '../core/gs1/scan_normalizer.dart';

import '../features/inventory/domain/inventory_repository.dart';
import '../features/inventory/domain/models.dart';
import '../features/medication_catalog/application/lookup_hints.dart';
import '../features/medication_catalog/domain/medication_enrichment_service.dart';
import '../features/medication_catalog/domain/models.dart';

class InventoryExporter {
  InventoryExporter({
    required this.repository,
    required this.enrichmentService,
    this.cnpLinks,
  });

  final InventoryRepository repository;
  final MedicationEnrichmentService enrichmentService;

  /// Ligações EAN → CNP aprendidas no telemóvel (null nos testes antigos).
  final CnpLinks? cnpLinks;

  /// CNP de cada produto do inventário: o do DataMatrix (AI 714), o que foi
  /// guardado para esse EAN, ou o próprio código quando já é o NN.
  Future<Map<String, String>> cnpByProduct(String sessionId) async {
    final events = await repository.listEventsForSession(sessionId);
    return cnpByProductFrom(events);
  }

  Map<String, String> cnpByProductFrom(Iterable<ScanEvent> events) {
    final links = cnpLinks?.all ?? const <String, String>{};
    final result = <String, String>{};
    for (final event in events) {
      if (event.isDeleted) continue;
      final cnp =
          cnpFromRaw(event.raw) ??
          links[event.productCode] ??
          (RegExp(r'^\d{7}$').hasMatch(event.productCode)
              ? event.productCode
              : null);
      if (cnp != null) result[event.productCode] = cnp;
    }
    return result;
  }

  Future<String> exportCsv(String sessionId) async {
    final summary = await _buildSessionSummary(sessionId);
    if (summary == null) {
      return '';
    }

    final buffer = StringBuffer()..writeln('code,name,quantity,expiry,lot');
    for (final item in summary.items) {
      buffer.writeln(
        [
          item.code,
          item.name,
          item.quantity.toString(),
          item.expiry ?? '',
          item.lot ?? '',
        ].map(_escapeCsv).join(','),
      );
    }
    return buffer.toString();
  }

  Future<String> exportJson(String sessionId) async {
    final summary = await _buildSessionSummary(sessionId);
    if (summary == null) {
      return '[]';
    }

    return const JsonEncoder.withIndent('  ').convert(
      summary.items
          .map(
            (item) => {
              'session': summary.session.name,
              'updated_at': summary.session.updatedAt.toIso8601String(),
              'code': item.code,
              'name': item.name,
              'quantity': item.quantity,
              'expiry': item.expiry,
              'lot': item.lot,
              'substancia': item.activeSubstance,
              'dosagem': item.strength,
              'forma': item.pharmaceuticalForm,
              'apresentacao': item.presentation,
              'titular': item.holder,
              'bula_url': item.leafletUrl,
              'rcm_url': item.rcmUrl,
              'fonte': item.sourceLabel,
            },
          )
          .toList(),
    );
  }

  Future<String> exportTxt(String sessionId) async {
    final summary = await _buildSessionSummary(sessionId);
    if (summary == null) {
      return '';
    }

    final buffer = StringBuffer()
      ..writeln('Inventário: ${summary.session.name}')
      ..writeln('Atualizada: ${_formatDateTime(summary.session.updatedAt)}')
      ..writeln('');

    for (final item in summary.items) {
      final expiry = item.expiry == null ? '' : ' | validade ${item.expiry}';
      final lot = item.lot == null || item.lot!.isEmpty
          ? ''
          : ' | lote ${item.lot}';
      buffer.writeln(
        '${item.code} - ${item.name} [${item.quantity}]$expiry$lot',
      );
    }

    return buffer.toString().trimRight();
  }

  /// Ficheiro de largura fixa (terminal portátil), segundo um perfil.
  /// Sifarma "Leitura de Terminais Portáteis" → separador Ficheiro usa
  /// "Dígitos do Código" 13, "Dígitos da Quantidade" 3, "Código, Quantidade".
  ///
  /// O Sifarma identifica o produto pelo CNP (o "NN" de 7 dígitos impresso
  /// na caixa), que vem no DataMatrix como AI(714). Quando a leitura o
  /// trouxe, exporta-se o CNP em vez do GTIN.
  ///
  /// Com [onlyCnp] (o ficheiro do Sifarma) só entram CNP: um código de barras
  /// do fabricante (EAN) sem CNP fica sempre de fora, mesmo que caiba no
  /// número de dígitos, porque o Sifarma não o reconhece como produto.
  Future<String> exportFixedWidth(
    String sessionId,
    FileProfile profile, {
    bool onlyCnp = false,
  }) async {
    final rows = await _fixedWidthRows(sessionId, onlyCnp: onlyCnp);
    return formatFixedWidth(
      rows.map((row) => (code: row.code, quantity: row.quantity)),
      profile,
    );
  }

  /// Produtos (código guardado) que não cabem no ficheiro do perfil, por
  /// exemplo caixas só com código de barras quando o Sifarma pede o CNP.
  Future<List<String>> fixedWidthSkipped(
    String sessionId,
    FileProfile profile, {
    bool onlyCnp = false,
  }) async {
    final rows = await _fixedWidthRows(sessionId, onlyCnp: onlyCnp);
    return [
      for (final row in rows)
        if (row.quantity > 0 &&
            fixedWidthCode(row.code, codeDigits: profile.codeDigits) == null)
          row.productCode,
    ];
  }

  Future<List<({String code, String productCode, int quantity})>>
  _fixedWidthRows(String sessionId, {bool onlyCnp = false}) async {
    final items = await repository.listItems(sessionId);
    final cnpByCode = await cnpByProduct(sessionId);
    return [
      for (final item in items)
        (
          // Sem CNP no ficheiro do Sifarma: código vazio, fica de fora.
          code:
              cnpByCode[item.productCode] ?? (onlyCnp ? '' : item.productCode),
          productCode: item.productCode,
          quantity: item.qty,
        ),
    ];
  }

  /// GTIN para mostrar: GTIN-14 com indicador 0 volta a EAN-13; códigos que
  /// não são GTIN/EAN (CNP, texto) devolvem null.
  static String? gtinForDisplay(String code) {
    if (!RegExp(r'^\d+$').hasMatch(code)) return null;
    if (code.length == 14 && code.startsWith('0')) return code.substring(1);
    if (code.length == 8 ||
        code.length == 12 ||
        code.length == 13 ||
        code.length == 14) {
      return code;
    }
    return null;
  }

  /// CNP (registo nacional PT, AI 714 do DataMatrix), 7 dígitos.
  static String? cnpFromRaw(String raw) => cnpFromGs1(raw);

  /// Uma linha por código, sem separador nem cabeçalho, campos com zeros à
  /// esquerda até aos dígitos do perfil, fim de linha CRLF. Códigos iguais
  /// depois da conversão são somados; quantidades acima do máximo do campo
  /// repartem-se por várias linhas. Códigos não numéricos ou maiores do que
  /// o campo ficam de fora (o programa de destino não os conseguiria ler).
  static String formatFixedWidth(
    Iterable<({String code, int quantity})> items,
    FileProfile profile,
  ) {
    final totals = <String, int>{};
    for (final item in items) {
      final code = fixedWidthCode(item.code, codeDigits: profile.codeDigits);
      if (code == null || item.quantity <= 0) continue;
      totals[code] = (totals[code] ?? 0) + item.quantity;
    }
    final maxQuantity = int.parse('9' * profile.quantityDigits);
    final buffer = StringBuffer();
    final codes = totals.keys.toList()..sort();
    for (final code in codes) {
      var remaining = totals[code]!;
      while (remaining > 0) {
        final quantity = remaining > maxQuantity ? maxQuantity : remaining;
        final qty = quantity.toString().padLeft(profile.quantityDigits, '0');
        final sep = profile.separator;
        buffer.write(
          profile.codeFirst ? '$code$sep$qty\r\n' : '$qty$sep$code\r\n',
        );
        remaining -= quantity;
      }
    }
    return buffer.toString();
  }

  /// GTIN-14 com indicador 0 (como as leituras EAN-13 ficam guardadas)
  /// volta a EAN-13; códigos mais curtos (EAN-8, CNP) levam zeros à esquerda.
  static String? fixedWidthCode(String raw, {int codeDigits = 13}) {
    var digits = raw.trim();
    if (!RegExp(r'^\d+$').hasMatch(digits)) return null;
    while (digits.length > codeDigits && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    if (digits.length > codeDigits) return null;
    return digits.padLeft(codeDigits, '0');
  }

  /// Modelo personalizado aplicado a cada produto (uma entrada por produto,
  /// pela ordem da exportação).
  Future<String> buildCustomPreview(String sessionId, String template) async {
    final summary = await _buildSessionSummary(sessionId);
    if (summary == null || summary.items.isEmpty) {
      return '...';
    }
    final now = DateTime.now();
    return summary.items
        .map((item) {
          final replacements = buildTemplateVariables(
            sessionName: summary.session.name,
            now: now,
            item: item,
          );
          var output = template;
          replacements.forEach((key, value) {
            output = output.replaceAll('{{$key}}', value);
          });
          return output;
        })
        .join('\n');
  }

  Map<String, String> buildTemplateVariables({
    required String sessionName,
    required DateTime now,
    required InventoryExportRow? item,
  }) {
    final cnp = item?.cnp ?? '';
    final gtin = item == null ? '' : gtinForDisplay(item.code) ?? '';
    final pharmacyCode = cnp.isNotEmpty
        ? cnp
        : (gtin.isNotEmpty ? gtin : item?.code ?? '');
    return <String, String>{
      // Código para a farmácia: CNP quando a caixa o traz, senão o EAN.
      'code': pharmacyCode,
      'codigo': pharmacyCode,
      'cnp': cnp,
      'gtin': gtin,
      'ean': gtin,
      'name': item?.name ?? '',
      'nome': item?.name ?? '',
      'quantity': item?.quantity.toString() ?? '0',
      'quantidade': item?.quantity.toString() ?? '0',
      'lot': item?.lot ?? '',
      'lote': item?.lot ?? '',
      'expiry': item?.expiry ?? '',
      'validade': item?.expiry ?? '',
      'session': sessionName,
      'sessao': sessionName,
      'data': _formatDate(now),
      'date': _formatDate(now),
      'substancia': item?.activeSubstance ?? '',
      'dosagem': item?.strength ?? '',
      'forma': item?.pharmaceuticalForm ?? '',
      'apresentacao': item?.presentation ?? '',
      'titular': item?.holder ?? '',
      'bula_url': item?.leafletUrl ?? '',
      'rcm_url': item?.rcmUrl ?? '',
      'fonte': item?.sourceLabel ?? 'Sem catálogo',
    };
  }

  Future<List<InventoryExportRow>> buildRows(String sessionId) async {
    final summary = await _buildSessionSummary(sessionId);
    return summary?.items ?? const [];
  }

  Future<_SessionSummary?> _buildSessionSummary(String sessionId) async {
    final session = await repository.getSession(sessionId);
    if (session == null) {
      return null;
    }

    final items = await repository.listItems(sessionId);
    final events = await repository.listEventsForSession(sessionId);
    final latestEventByCode = <String, ScanEvent>{};
    for (final event in events) {
      latestEventByCode[event.productCode] = event;
    }
    final cnpByCode = cnpByProductFrom(events);

    final rows = <InventoryExportRow>[];
    for (final item in items) {
      final event = latestEventByCode[item.productCode];
      final hints = event == null
          ? LookupHints.fromInventoryItem(item)
          : LookupHints.fromScanEvent(event);
      final resolution = await enrichmentService.resolveNow(hints);
      final metadata = resolution.medication?.entry;
      rows.add(
        InventoryExportRow(
          code: item.productCode,
          cnp: cnpByCode[item.productCode],
          name: metadata?.displayName ?? item.productCode,
          quantity: item.qty,
          expiry: _formatExpiry(event?.expiry),
          lot: event?.lot,
          activeSubstance: metadata?.activeSubstance,
          strength: metadata?.strength,
          pharmaceuticalForm: metadata?.pharmaceuticalForm,
          presentation: metadata?.presentation,
          holder: metadata?.holder,
          leafletUrl: metadata?.leafletUrl,
          rcmUrl: metadata?.rcmUrl,
          sourceLabel: _sourceLabel(resolution),
        ),
      );
    }

    rows.sort((a, b) => a.code.compareTo(b.code));
    return _SessionSummary(session: session, items: rows);
  }

  String _sourceLabel(MedicationResolution resolution) {
    switch (resolution.preferredSourceName) {
      case MedicationSource.csvManual:
        return 'CSV';
      case MedicationSource.photoConfirmed:
        return 'Foto confirmada';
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

  String _escapeCsv(String value) {
    final needsQuotes =
        value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuotes) {
      return value;
    }
    final escaped = value.replaceAll('"', '""');
    return '"$escaped"';
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }

  String _formatDate(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return '$day/$month/${local.year}';
  }

  String? _formatExpiry(DateTime? expiry) {
    if (expiry == null) {
      return null;
    }
    final day = expiry.day.toString().padLeft(2, '0');
    final month = expiry.month.toString().padLeft(2, '0');
    return '$day/$month/${expiry.year}';
  }
}

class InventoryExportRow {
  const InventoryExportRow({
    required this.code,
    this.cnp,
    required this.name,
    required this.quantity,
    required this.expiry,
    required this.lot,
    required this.activeSubstance,
    required this.strength,
    required this.pharmaceuticalForm,
    required this.presentation,
    required this.holder,
    required this.leafletUrl,
    required this.rcmUrl,
    required this.sourceLabel,
  });

  /// Código lido e guardado (GTIN-14, EAN-8, CNP ou texto).
  final String code;

  /// CNP (NN da caixa, 7 dígitos) quando a leitura o trouxe.
  final String? cnp;
  final String name;
  final int quantity;
  final String? expiry;
  final String? lot;
  final String? activeSubstance;
  final String? strength;
  final String? pharmaceuticalForm;
  final String? presentation;
  final String? holder;
  final String? leafletUrl;
  final String? rcmUrl;
  final String sourceLabel;
}

class _SessionSummary {
  const _SessionSummary({required this.session, required this.items});

  final InventorySession session;
  final List<InventoryExportRow> items;
}
