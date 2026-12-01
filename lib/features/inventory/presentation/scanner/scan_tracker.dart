// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Estado de cada código visível na câmara.
enum TrackedCodeStatus {
  /// Visto, ainda a confirmar (códigos de barras precisam de 2 imagens).
  reading,

  /// À espera de decisão (ex.: a perguntar quantas embalagens).
  needsQuantity,

  /// Contado agora.
  counted,

  /// Esta embalagem (mesmo número de série) já estava contada.
  alreadyCounted,

  /// Lido mas não deu registo válido.
  rejected,

  /// A pessoa escolheu não contar (ex.: sem CNP). Moldura discreta, sem
  /// texto: o aviso já foi dado na pergunta.
  skipped,
}

/// Um código detetado numa imagem, já em coordenadas do ecrã.
class CodeDetection {
  const CodeDetection({
    required this.raw,
    required this.format,
    required this.quad,
  });

  final String raw;

  /// Formato no estilo do motor (`DATA_MATRIX`, `EAN_13`, ...).
  final String format;

  /// 4 cantos (sentido horário a partir do canto superior esquerdo).
  final List<Offset> quad;

  bool get isDataMatrix => format == 'DATA_MATRIX';
}

class TrackedCode {
  TrackedCode._({
    required this.id,
    required this.raw,
    required this.format,
    required this.quad,
    required this.firstSeenAt,
    required this.lastSeenAt,
  });

  final int id;
  final String raw;
  final String format;
  List<Offset> quad;
  final DateTime firstSeenAt;
  DateTime lastSeenAt;
  int hits = 1;
  TrackedCodeStatus status = TrackedCodeStatus.reading;
  DateTime statusChangedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Texto curto mostrado junto ao código (ex.: "+1", "×3").
  String? badge;

  /// Já foi entregue ao ecrã para decidir o que fazer com ele.
  bool handled = false;

  bool get isDataMatrix => format == 'DATA_MATRIX';

  /// Data Matrix traz verificação forte (1 imagem chega); códigos de
  /// barras confirmam-se em 3 imagens, para não contar leituras erradas.
  bool get isStable => hits >= (isDataMatrix ? 1 : 3);
  Offset get center => quadCenter(quad);
  double get size => quadSize(quad);
}

/// Segue vários códigos ao mesmo tempo entre imagens da câmara.
///
/// Cada deteção junta-se ao código com o mesmo conteúdo mais próximo; dois
/// códigos de barras iguais visíveis ao mesmo tempo são duas embalagens.
/// Um código que desaparece por instantes (tremor, reflexo) e volta perto
/// do mesmo sítio mantém o estado, para não ser contado duas vezes.
class ScanTracker extends ChangeNotifier {
  ScanTracker({
    this.lostAfter = const Duration(milliseconds: 450),
    this.rememberFor = const Duration(milliseconds: 1500),
  });

  final Duration lostAfter;
  final Duration rememberFor;

  /// Depois de "Não contar", quanto tempo até voltar a perguntar.
  static const Duration skipCooldown = Duration(seconds: 2);

  final List<TrackedCode> _tracks = [];
  final List<TrackedCode> _ghosts = [];
  int _nextId = 1;

  List<TrackedCode> get tracks => List.unmodifiable(_tracks);

  /// Recebe as deteções de uma imagem e devolve os códigos que ficaram
  /// estáveis agora e ainda não foram tratados.
  List<TrackedCode> update(List<CodeDetection> detections, DateTime now) {
    final matched = <TrackedCode>{};
    for (final detection in _dedupe(detections)) {
      final quad = normalizeQuad(
        detection.quad,
        linear: !detection.isDataMatrix,
      );
      if (quad == null) continue;
      final center = quadCenter(quad);
      final track = _closest(
        _tracks.where((t) => t.raw == detection.raw && !matched.contains(t)),
        center,
        quadSize(quad),
      );
      if (track != null) {
        track
          ..quad = quad
          ..lastSeenAt = now
          ..hits += 1;
        matched.add(track);
        continue;
      }
      // Código de barras diferente exatamente onde já seguimos outro:
      // é quase sempre uma leitura errada do mesmo código (movimento,
      // reflexo). Não cria produto fantasma.
      if (!detection.isDataMatrix && _conflictsWithTracked(detection, center)) {
        continue;
      }
      final created = TrackedCode._(
        id: _nextId++,
        raw: detection.raw,
        format: detection.format,
        quad: quad,
        firstSeenAt: now,
        lastSeenAt: now,
      );
      final ghost = _closest(
        // Um código que a pessoa decidiu não contar volta a perguntar
        // quando sai da câmara e reaparece (pode mudar de ideias).
        _ghosts.where(
          (g) =>
              g.raw == detection.raw && g.status != TrackedCodeStatus.skipped,
        ),
        center,
        quadSize(quad),
        reach: 2.5,
      );
      if (ghost != null) {
        _ghosts.remove(ghost);
        created
          ..hits = ghost.hits + 1
          ..handled = ghost.handled
          ..status = ghost.status
          ..statusChangedAt = ghost.statusChangedAt
          ..badge = ghost.badge;
      }
      _tracks.add(created);
      matched.add(created);
    }

    final lost = _tracks
        .where((t) => now.difference(t.lastSeenAt) > lostAfter)
        .toList();
    for (final track in lost) {
      _tracks.remove(track);
      _ghosts.add(track);
    }
    _ghosts.removeWhere((g) => now.difference(g.lastSeenAt) > rememberFor);

    // "Não contar": passado um momento, a mesma caixa ainda à vista volta
    // ao fluxo normal (pergunta outra vez).
    for (final track in _tracks) {
      if (track.status == TrackedCodeStatus.skipped &&
          now.difference(track.statusChangedAt) >= skipCooldown) {
        track
          ..handled = false
          ..status = TrackedCodeStatus.reading
          ..badge = null;
      }
    }
    final ready = _tracks.where((t) => t.isStable && !t.handled).toList();
    for (final track in ready) {
      track.handled = true;
    }
    notifyListeners();
    return ready;
  }

  /// Códigos visíveis com este conteúdo (inclui os que piscaram há pouco).
  List<TrackedCode> visibleWithRaw(String raw) =>
      _tracks.where((t) => t.raw == raw).toList();

  void setStatus(
    Iterable<TrackedCode> tracks,
    TrackedCodeStatus status, {
    String? badge,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    for (final track in tracks) {
      track
        ..status = status
        ..statusChangedAt = at
        ..badge = badge;
    }
    notifyListeners();
  }

  void clear() {
    _tracks.clear();
    _ghosts.clear();
    notifyListeners();
  }

  /// O mesmo código lido duas vezes no mesmo sítio da mesma imagem (o
  /// leitor às vezes devolve-o em dobro, sobretudo rodado) é uma só caixa.
  /// Duas caixas iguais lado a lado ficam afastadas e contam as duas.
  List<CodeDetection> _dedupe(List<CodeDetection> detections) {
    final kept = <CodeDetection>[];
    for (final detection in detections) {
      if (detection.quad.length < 4) continue;
      final center = quadCenter(detection.quad);
      final size = quadSize(detection.quad);
      final duplicate = kept.any(
        (other) =>
            other.raw == detection.raw &&
            (quadCenter(other.quad) - center).distance <
                math.max(size, quadSize(other.quad)) * 0.6,
      );
      if (!duplicate) kept.add(detection);
    }
    return kept;
  }

  bool _conflictsWithTracked(CodeDetection detection, Offset center) {
    final size = quadSize(detection.quad);
    return _tracks.any(
      (t) =>
          !t.isDataMatrix &&
          t.raw != detection.raw &&
          t.hits >= 2 &&
          (t.center - center).distance < math.max(t.size, size) * 0.5,
    );
  }

  TrackedCode? _closest(
    Iterable<TrackedCode> candidates,
    Offset center,
    double size, {
    double reach = 1.2,
  }) {
    TrackedCode? best;
    var bestDistance = double.infinity;
    for (final candidate in candidates) {
      final distance = (candidate.center - center).distance;
      // Alcance proporcional ao tamanho do código: caixas iguais lado a
      // lado não se confundem numa só.
      final limit = math.max(24.0, math.max(size, candidate.size) * reach);
      if (distance <= limit && distance < bestDistance) {
        best = candidate;
        bestDistance = distance;
      }
    }
    return best;
  }
}

Offset quadCenter(List<Offset> quad) {
  var x = 0.0;
  var y = 0.0;
  for (final point in quad) {
    x += point.dx;
    y += point.dy;
  }
  return Offset(x / quad.length, y / quad.length);
}

/// Maior diagonal do quadrilátero.
double quadSize(List<Offset> quad) =>
    math.max((quad[0] - quad[2]).distance, (quad[1] - quad[3]).distance);

/// Garante 4 cantos com área visível. Os códigos de barras lineares às
/// vezes chegam só como uma linha de leitura: ganham altura proporcional
/// ao comprimento, na perpendicular (funciona com o código rodado).
List<Offset>? normalizeQuad(List<Offset> quad, {required bool linear}) {
  if (quad.length < 4) return null;
  final points = quad.take(4).toList();
  final left = (points[0] + points[3]) / 2;
  final right = (points[1] + points[2]) / 2;
  final axis = right - left;
  final length = axis.distance;
  if (length < 4) return null;
  final height =
      ((points[3] - points[0]).distance + (points[2] - points[1]).distance) / 2;
  final minHeight = linear ? length * 0.32 : length * 0.6;
  if (height >= minHeight) return points;
  final normal = Offset(-axis.dy / length, axis.dx / length);
  final half = normal * (minHeight / 2);
  return [left - half, right - half, right + half, left + half];
}
