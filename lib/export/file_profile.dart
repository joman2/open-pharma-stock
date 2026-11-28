// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

/// Formato de linha "código + quantidade" para terminais portáteis e
/// programas de farmácia. Cada campo leva zeros à esquerda até ao número de
/// dígitos obrigatório; os campos podem ter separador; linhas em CRLF.
///
/// Usado pelo modo Sifarma (configuração única, só dígitos) e pelos perfis
/// guardados para outros ficheiros.
class FileProfile {
  const FileProfile({
    required this.id,
    required this.name,
    this.codeFirst = true,
    this.codeDigits = 13,
    this.quantityDigits = 3,
    this.separator = ',',
    this.extension = 'txt',
  });

  static const minDigits = 1;
  static const maxCodeDigits = 20;
  static const maxQuantityDigits = 9;

  static const separators = <String, String>{
    ',': 'Vírgula',
    ';': 'Ponto e vírgula',
    '\t': 'Tab',
    '': 'Nenhum',
  };
  static const extensions = ['txt', 'csv'];

  /// Sifarma "Leitura de Terminais Portáteis" → Ficheiro: código de 7
  /// dígitos (CNP, o "NN" da caixa) e quantidade de 3, ordem "Código,
  /// Quantidade". Leitura por posições fixas: sem separador (com vírgula o
  /// Sifarma rejeita as linhas).
  static const sifarma = FileProfile(
    id: 'sifarma',
    name: 'Sifarma',
    codeDigits: 7,
    separator: '',
  );

  /// Sem perfis por defeito: o Sifarma já tem o seu formato; perfis são
  /// para outros programas e cria-os quem precisar.
  static const defaultProfiles = <FileProfile>[];

  /// Formato usado se for pedido um perfil sem haver nenhum.
  static const fallback = FileProfile(id: 'perfil', name: 'Perfil');

  /// O perfil de exemplo antigo ("Quantidade 3 + código 13"), retirado.
  static bool _isOldSample(FileProfile p) =>
      p.id == 'qtd3-cod13' &&
      !p.codeFirst &&
      p.codeDigits == 13 &&
      p.quantityDigits == 3;

  final String id;
  final String name;
  final bool codeFirst;
  final int codeDigits;
  final int quantityDigits;
  final String separator;
  final String extension;

  FileProfile copyWith({
    String? id,
    String? name,
    bool? codeFirst,
    int? codeDigits,
    int? quantityDigits,
    String? separator,
    String? extension,
  }) => FileProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    codeFirst: codeFirst ?? this.codeFirst,
    codeDigits: codeDigits ?? this.codeDigits,
    quantityDigits: quantityDigits ?? this.quantityDigits,
    separator: separator ?? this.separator,
    extension: extension ?? this.extension,
  );

  String get separatorLabel => separators[separator] ?? 'Vírgula';

  /// Resumo curto, ex.: "código 13, quantidade 3 · vírgula · .txt".
  String get layoutLabel {
    final fields = codeFirst
        ? 'código $codeDigits, quantidade $quantityDigits'
        : 'quantidade $quantityDigits, código $codeDigits';
    return '$fields · ${separatorLabel.toLowerCase()} · .$extension';
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'codeFirst': codeFirst,
    'codeDigits': codeDigits,
    'quantityDigits': quantityDigits,
    'separator': separator,
    'extension': extension,
  };

  static FileProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final codeDigits = json['codeDigits'];
    final quantityDigits = json['quantityDigits'];
    if (id is! String || id.isEmpty || name is! String) return null;
    if (codeDigits is! int || quantityDigits is! int) return null;
    final separator = json['separator'];
    final extension = json['extension'];
    return FileProfile(
      id: id,
      name: name.trim().isEmpty ? 'Perfil' : name.trim(),
      codeFirst: json['codeFirst'] != false,
      codeDigits: codeDigits.clamp(minDigits, maxCodeDigits),
      quantityDigits: quantityDigits.clamp(minDigits, maxQuantityDigits),
      separator: separators.containsKey(separator) ? separator as String : ',',
      extension: extensions.contains(extension) ? extension as String : 'txt',
    );
  }

  static String encode(FileProfile profile) => jsonEncode(profile.toJson());

  static FileProfile decode(String? raw, FileProfile fallback) {
    if (raw == null || raw.isEmpty) return fallback;
    try {
      return fromJson(jsonDecode(raw)) ?? fallback;
    } on FormatException {
      return fallback;
    }
  }

  static String encodeList(List<FileProfile> profiles) =>
      jsonEncode(profiles.map((p) => p.toJson()).toList());

  /// Perfis guardados (pode ser vazia). O antigo perfil de exemplo, se
  /// nunca foi alterado, deixa de aparecer.
  static List<FileProfile> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return defaultProfiles;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return defaultProfiles;
      return decoded
          .map(fromJson)
          .whereType<FileProfile>()
          .where((p) => !_isOldSample(p))
          .toList();
    } on FormatException {
      return defaultProfiles;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is FileProfile &&
      other.id == id &&
      other.name == name &&
      other.codeFirst == codeFirst &&
      other.codeDigits == codeDigits &&
      other.quantityDigits == quantityDigits &&
      other.separator == separator &&
      other.extension == extension;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    codeFirst,
    codeDigits,
    quantityDigits,
    separator,
    extension,
  );
}
