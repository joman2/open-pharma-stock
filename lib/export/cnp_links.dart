// SPDX-License-Identifier: GPL-3.0-or-later
//
// O código de barras de muitas caixas é o EAN do fabricante, não o CNP
// (o NN de 7 dígitos que o Sifarma pede). Não há conta que leve de um ao
// outro: a app aprende a ligação uma vez (escrita pelo utilizador ou lida
// num DataMatrix com AI 714) e guarda-a no telemóvel. Entra nas cópias de
// segurança com as outras preferências.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class CnpLinks {
  CnpLinks(this._preferences);

  static const storageKey = 'catalog.cnp_links';
  static final _cnpPattern = RegExp(r'^\d{7}$');

  final SharedPreferences _preferences;

  static bool isValidCnp(String value) => _cnpPattern.hasMatch(value);

  Map<String, String> get all {
    final raw = _preferences.getString(storageKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is String && isValidCnp(entry.value as String))
            entry.key.toString(): entry.value as String,
      };
    } on FormatException {
      return const {};
    }
  }

  /// CNP guardado para este código de produto (GTIN/EAN), se houver.
  String? cnpFor(String productCode) => all[productCode];

  Future<void> link(String productCode, String cnp) async {
    if (!isValidCnp(cnp) || productCode == cnp) return;
    final next = Map<String, String>.from(all);
    if (next[productCode] == cnp) return;
    next[productCode] = cnp;
    await _preferences.setString(storageKey, jsonEncode(next));
  }

  /// Esquece o CNP escrito para este código (ex.: estava errado).
  Future<void> unlink(String productCode) async {
    final next = Map<String, String>.from(all);
    if (next.remove(productCode) == null) return;
    await _preferences.setString(storageKey, jsonEncode(next));
  }

  /// Esquece todos os CNP escritos à mão (ex.: para recomeçar testes).
  Future<int> clear() async {
    final count = all.length;
    await _preferences.remove(storageKey);
    return count;
  }
}
