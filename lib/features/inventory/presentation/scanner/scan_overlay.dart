// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'scan_tracker.dart';

/// Molduras animadas à volta de todos os códigos visíveis.
///
/// A câmara só é analisada umas poucas vezes por segundo; aqui cada
/// moldura desliza a 60 fps até à última posição conhecida, muda de cor
/// suavemente conforme o estado e desvanece quando o código sai de vista.
class ScanOverlay extends StatefulWidget {
  const ScanOverlay({super.key, required this.tracker});

  final ScanTracker tracker;

  @override
  State<ScanOverlay> createState() => _ScanOverlayState();
}

class _ScanOverlayState extends State<ScanOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final Map<int, _AnimatedCode> _codes = {};
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    widget.tracker.addListener(_syncTargets);
    _syncTargets();
  }

  @override
  void didUpdateWidget(covariant ScanOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tracker != widget.tracker) {
      oldWidget.tracker.removeListener(_syncTargets);
      widget.tracker.addListener(_syncTargets);
      _syncTargets();
    }
  }

  @override
  void dispose() {
    widget.tracker.removeListener(_syncTargets);
    _ticker.dispose();
    super.dispose();
  }

  void _syncTargets() {
    final visible = <int>{};
    for (final track in widget.tracker.tracks) {
      visible.add(track.id);
      final code = _codes.putIfAbsent(
        track.id,
        () => _AnimatedCode(
          quad: List.of(track.quad),
          color: scanStatusColor(track.status),
        ),
      );
      code
        ..target = List.of(track.quad)
        ..visible = true
        ..status = track.status
        ..badge = track.badge
        ..isDataMatrix = track.isDataMatrix;
      if (code.lastStatus != track.status) {
        if (track.status == TrackedCodeStatus.counted ||
            track.status == TrackedCodeStatus.alreadyCounted ||
            track.status == TrackedCodeStatus.rejected) {
          code.pulse = 1;
        }
        code.lastStatus = track.status;
      }
    }
    for (final entry in _codes.entries) {
      if (!visible.contains(entry.key)) entry.value.visible = false;
    }
    if (!_ticker.isActive && _codes.isNotEmpty) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = elapsed;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // Aproximação exponencial: segue o código sem saltos nem atraso visível.
    final follow = reduceMotion ? 1.0 : 1 - math.exp(-dt / 0.055);
    final fade = 1 - math.exp(-dt / 0.09);
    var moving = false;
    _codes.removeWhere((_, code) {
      for (var i = 0; i < 4; i++) {
        final next = Offset.lerp(code.quad[i], code.target[i], follow)!;
        if ((next - code.target[i]).distance > 0.3) moving = true;
        code.quad[i] = next;
      }
      final targetOpacity = code.visible ? 1.0 : 0.0;
      code.opacity += (targetOpacity - code.opacity) * fade;
      if ((code.opacity - targetOpacity).abs() > 0.01) moving = true;
      code.color = Color.lerp(code.color, scanStatusColor(code.status), fade)!;
      if (code.pulse > 0) {
        code.pulse = math.max(0, code.pulse - dt / 0.45);
        moving = true;
      }
      return !code.visible && code.opacity < 0.02;
    });
    setState(() {});
    if (!moving && _codes.values.every((c) => c.visible)) {
      _ticker.stop();
    } else if (_codes.isEmpty) {
      _ticker.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _ScanOverlayPainter(
          codes: _codes.values.toList(),
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
        size: Size.infinite,
      ),
    );
  }
}

Color scanStatusColor(TrackedCodeStatus status) => switch (status) {
  TrackedCodeStatus.reading => const Color(0xFFFFFFFF),
  TrackedCodeStatus.needsQuantity => const Color(0xFFFFD166),
  TrackedCodeStatus.counted => const Color(0xFF5CE1A8),
  TrackedCodeStatus.alreadyCounted => const Color(0xFF8BD7FF),
  TrackedCodeStatus.rejected => const Color(0xFFFF8A80),
  TrackedCodeStatus.skipped => const Color(0x99FFFFFF),
};

String _statusLabel(TrackedCodeStatus status) => switch (status) {
  TrackedCodeStatus.reading => 'A ler',
  TrackedCodeStatus.needsQuantity => 'Quantas?',
  TrackedCodeStatus.counted => 'Contada',
  TrackedCodeStatus.alreadyCounted => 'Já contada',
  TrackedCodeStatus.rejected => 'Não reconhecido',
  TrackedCodeStatus.skipped => '',
};

class _AnimatedCode {
  _AnimatedCode({required this.quad, required this.color})
    : target = List.of(quad);

  final List<Offset> quad;
  List<Offset> target;
  Color color;
  double opacity = 0;
  double pulse = 0;
  bool visible = true;
  bool isDataMatrix = false;
  TrackedCodeStatus status = TrackedCodeStatus.reading;
  TrackedCodeStatus? lastStatus;
  String? badge;
}

class _ScanOverlayPainter extends CustomPainter {
  _ScanOverlayPainter({required this.codes, required this.textStyle});

  final List<_AnimatedCode> codes;
  final TextStyle? textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    for (final code in codes) {
      if (code.opacity <= 0.01) continue;
      final quad = _inflate(code.quad, code.isDataMatrix ? 6 : 8);
      final path = _roundedQuad(quad, code.isDataMatrix ? 8 : 6);
      final color = code.color;
      final alpha = code.opacity;
      final reading = code.status == TrackedCodeStatus.reading;

      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: (reading ? 0.06 : 0.16) * alpha),
      );
      if (code.pulse > 0) {
        canvas.drawPath(
          _roundedQuad(_inflate(quad, 14 * (1 - code.pulse)), 10),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = color.withValues(alpha: 0.7 * code.pulse * alpha),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = reading ? 2 : 3
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: (reading ? 0.75 : 1) * alpha),
      );
      _paintBadge(canvas, size, code, quad, alpha);
    }
  }

  void _paintBadge(
    Canvas canvas,
    Size size,
    _AnimatedCode code,
    List<Offset> quad,
    double alpha,
  ) {
    final label = [
      _statusLabel(code.status),
      if (code.badge != null) code.badge!,
    ].join(' · ');
    final icon = switch (code.status) {
      TrackedCodeStatus.counted => '✓ ',
      TrackedCodeStatus.alreadyCounted => '↺ ',
      TrackedCodeStatus.rejected => '✕ ',
      TrackedCodeStatus.needsQuantity => '? ',
      TrackedCodeStatus.reading || TrackedCodeStatus.skipped => '',
    };
    final painter = TextPainter(
      text: TextSpan(
        text: '$icon$label',
        style: (textStyle ?? const TextStyle(fontSize: 12)).copyWith(
          color:
              (code.status == TrackedCodeStatus.reading
                      ? Colors.white
                      : const Color(0xFF0E1A16))
                  .withValues(alpha: alpha),
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: size.width - 16);
    final top = quad.map((p) => p.dy).reduce(math.min);
    final center = quadCenter(quad);
    final width = painter.width + 16;
    final height = painter.height + 8;
    final left = (center.dx - width / 2).clamp(
      4.0,
      math.max(4.0, size.width - width - 4),
    );
    var y = top - height - 6;
    // Junto ao topo a faixa de estado tapava a etiqueta: vai para baixo.
    if (y < 60) {
      y = quad.map((p) => p.dy).reduce(math.max) + 6;
    }
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left.toDouble(), y, width, height),
      Radius.circular(height / 2),
    );
    final background = code.status == TrackedCodeStatus.reading
        ? Colors.black.withValues(alpha: 0.55 * alpha)
        : code.color.withValues(alpha: alpha);
    canvas.drawRRect(rect, Paint()..color = background);
    painter.paint(canvas, Offset(left + 8.0, y + 4));
  }

  List<Offset> _inflate(List<Offset> quad, double by) {
    final center = quadCenter(quad);
    return [for (final p in quad) p + _unit(p - center) * by];
  }

  Offset _unit(Offset v) {
    final d = v.distance;
    return d == 0 ? Offset.zero : v / d;
  }

  Path _roundedQuad(List<Offset> quad, double radius) {
    final path = Path();
    for (var i = 0; i < 4; i++) {
      final prev = quad[(i + 3) % 4];
      final current = quad[i];
      final next = quad[(i + 1) % 4];
      final r = math.min(
        radius,
        math.min((current - prev).distance, (next - current).distance) / 3,
      );
      final a = current + _unit(prev - current) * r;
      final b = current + _unit(next - current) * r;
      if (i == 0) {
        path.moveTo(a.dx, a.dy);
      } else {
        path.lineTo(a.dx, a.dy);
      }
      path.quadraticBezierTo(current.dx, current.dy, b.dx, b.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(covariant _ScanOverlayPainter oldDelegate) => true;
}

/// Cantos de um código em coordenadas da imagem da câmara convertidos para
/// o ecrã, com a pré-visualização em modo "cover" (cortada ao centro).
List<Offset> mapCornersToPreview(
  List<Offset> corners,
  Size textureSize,
  Size previewSize,
) {
  final scale = math.max(
    previewSize.width / textureSize.width,
    previewSize.height / textureSize.height,
  );
  final dx = (previewSize.width - textureSize.width * scale) / 2;
  final dy = (previewSize.height - textureSize.height * scale) / 2;
  return [
    for (final c in corners) Offset(dx + c.dx * scale, dy + c.dy * scale),
  ];
}

/// Etiqueta curta de um código, ex.: "✓ Contada · total 3".
String scanTrackLabel(TrackedCode track) {
  final icon = switch (track.status) {
    TrackedCodeStatus.counted => '✓ ',
    TrackedCodeStatus.alreadyCounted => '↺ ',
    TrackedCodeStatus.rejected => '✕ ',
    TrackedCodeStatus.needsQuantity => '? ',
    TrackedCodeStatus.reading || TrackedCodeStatus.skipped => '',
  };
  final badge = track.badge;
  if (track.status == TrackedCodeStatus.skipped) return '';
  // À espera de uma resposta: a etiqueta diz qual ("Quantas?" ou "CNP?").
  if ((track.status == TrackedCodeStatus.needsQuantity ||
          track.status == TrackedCodeStatus.rejected) &&
      badge != null) {
    return '$icon$badge';
  }
  return '$icon${_statusLabel(track.status)}${badge == null ? '' : ' · $badge'}';
}

/// Molduras em JSON para o desenho no browser (cantos em px do ecrã).
String scanTracksJson(List<TrackedCode> tracks) {
  String hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  return jsonEncode([
    for (final t in tracks)
      {
        'id': t.id,
        'quad': [
          for (final p in t.quad) [p.dx, p.dy],
        ],
        'color': hex(scanStatusColor(t.status)),
        'label': scanTrackLabel(t),
        'reading': t.status == TrackedCodeStatus.reading,
      },
  ]);
}
