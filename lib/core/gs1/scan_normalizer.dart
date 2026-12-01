import 'gs1_parser.dart';

class CodeType {
  static const String gtin = 'GTIN';
  static const String ean = 'EAN';
  static const String raw = 'RAW';
  static const String ptReg = 'PT_REG';
}

class NormalizedScan {
  const NormalizedScan({required this.productCode, required this.codeType});

  final String productCode;
  final String codeType;
}

/// País do código nacional de medicamento (NHRN, AIs 710–719 da GS1) que
/// um DataMatrix traz em vez do CNP português (AI 714), ex.: "Espanha" para
/// o 712. Null se trouxer o 714 ou nenhum. Lista da GS1 (ref.gs1.org/ai):
/// 710 Alemanha (PZN), 711 França (CIP), 712 Espanha (CN), 713 Brasil
/// (DRN), 714 Portugal (AIM), 715 EUA (NDC), 716 Itália (AIC), 717 Costa
/// Rica. Um 71x sem país conhecido diz "outro país".
String? foreignNhrnCountry(String raw) {
  const countries = {
    '710': 'Alemanha',
    '711': 'França',
    '712': 'Espanha',
    '713': 'Brasil',
    '715': 'Estados Unidos',
    '716': 'Itália',
    '717': 'Costa Rica',
  };
  final extras = Gs1Parser().parse(raw.trim()).extras;
  if (extras.containsKey('714')) return null;
  for (final ai in extras.keys) {
    if (ai.length == 3 && ai.startsWith('71')) {
      return countries[ai] ?? 'outro país';
    }
  }
  return null;
}

/// CNP (número de registo PT, AI 714) que um DataMatrix GS1 traz, 7 dígitos.
String? cnpFromGs1(String raw) {
  final value = Gs1Parser().parse(raw.trim()).extras['714'];
  final digits = value?.replaceAll(RegExp(r'\D'), '');
  if (digits == null || !RegExp(r'^\d{7}$').hasMatch(digits)) return null;
  return digits;
}

/// Código de produto que é o próprio CNP (código de barras do NN, 7 dígitos).
bool isPlainCnp(String productCode, String codeType) =>
    (codeType == CodeType.raw || codeType == CodeType.ptReg) &&
    RegExp(r'^\d{7}$').hasMatch(productCode);

NormalizedScan normalizeScan(String raw, {String? formatHint}) {
  final cleaned = raw.trim();
  final parsed = Gs1Parser().parse(cleaned);
  final gtin = parsed.gtin;
  if (gtin != null) {
    return NormalizedScan(productCode: gtin, codeType: CodeType.gtin);
  }

  final ptReg = parsed.extras['714']?.replaceAll(RegExp(r'\D'), '');
  if (ptReg != null && RegExp(r'^\d{7}$').hasMatch(ptReg)) {
    return NormalizedScan(productCode: ptReg, codeType: CodeType.ptReg);
  }

  if (RegExp(r'^\d{13}$').hasMatch(cleaned)) {
    final gtin14 = '0$cleaned';
    return NormalizedScan(productCode: gtin14, codeType: CodeType.gtin);
  }

  // UPC-A (12 dígitos, ex.: produtos americanos) e GTIN-14 (ITF-14): o
  // mesmo GTIN-14 que o DataMatrix da caixa traz, para serem o mesmo
  // produto. Só com dígito de controlo certo (senão é outro código).
  if (RegExp(r'^\d{12}$').hasMatch(cleaned) && _gtinCheckOk(cleaned)) {
    return NormalizedScan(productCode: '00$cleaned', codeType: CodeType.gtin);
  }
  if (RegExp(r'^\d{14}$').hasMatch(cleaned) && _gtinCheckOk(cleaned)) {
    return NormalizedScan(productCode: cleaned, codeType: CodeType.gtin);
  }

  // UPC-E (código curto americano): expande para UPC-A e daí para GTIN-14.
  final hint = formatHint?.toUpperCase().replaceAll('-', '_');
  if (hint == 'UPC_E') {
    final upcA = expandUpcE(cleaned);
    if (upcA != null) {
      return NormalizedScan(productCode: '00$upcA', codeType: CodeType.gtin);
    }
  }

  // EAN-8: o GTIN-14 leva 6 zeros à esquerda (o mesmo do DataMatrix).
  if (RegExp(r'^\d{8}$').hasMatch(cleaned) && _gtinCheckOk(cleaned)) {
    return NormalizedScan(
      productCode: '000000$cleaned',
      codeType: CodeType.gtin,
    );
  }

  if (RegExp(r'^\d{8}$').hasMatch(cleaned)) {
    return NormalizedScan(productCode: cleaned, codeType: CodeType.ean);
  }

  return NormalizedScan(productCode: cleaned, codeType: CodeType.raw);
}

/// Dígito de controlo GS1 (EAN/UPC/GTIN): pesos 3 e 1 a partir da direita.
bool _gtinCheckOk(String digits) {
  var sum = 0;
  for (var i = 0; i < digits.length - 1; i++) {
    final d = digits.codeUnitAt(digits.length - 2 - i) - 48;
    sum += i.isEven ? d * 3 : d;
  }
  return (10 - sum % 10) % 10 == digits.codeUnitAt(digits.length - 1) - 48;
}

/// UPC-E (6, 7 ou 8 dígitos: sistema + 6 dados + controlo) para UPC-A de
/// 12 dígitos, pela regra GS1. Null se não for um UPC-E válido.
String? expandUpcE(String value) {
  var digits = value;
  if (!RegExp(r'^\d{6,8}$').hasMatch(digits)) return null;
  if (digits.length == 6) digits = '0$digits';
  final ns = digits[0];
  if (ns != '0' && ns != '1') return null;
  final d = digits.substring(1, 7);
  final last = d[5];
  final String body;
  switch (last) {
    case '0' || '1' || '2':
      body = '${d.substring(0, 2)}${last}0000${d.substring(2, 5)}';
    case '3':
      body = '${d.substring(0, 3)}00000${d.substring(3, 5)}';
    case '4':
      body = '${d.substring(0, 4)}00000${d[4]}';
    default:
      body = '${d.substring(0, 5)}0000$last';
  }
  final withoutCheck = '$ns$body';
  // Calcula o dígito de controlo do UPC-A.
  var sum = 0;
  for (var i = 0; i < withoutCheck.length; i++) {
    final n = withoutCheck.codeUnitAt(withoutCheck.length - 1 - i) - 48;
    sum += i.isEven ? n * 3 : n;
  }
  final check = (10 - sum % 10) % 10;
  if (digits.length == 8 && digits[7] != '$check') return null;
  return '$withoutCheck$check';
}
