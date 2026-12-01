// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/features/inventory/presentation/scanner/scan_tracker.dart';

List<Offset> box(double x, double y, {double w = 120, double h = 50}) => [
  Offset(x, y),
  Offset(x + w, y),
  Offset(x + w, y + h),
  Offset(x, y + h),
];

CodeDetection ean(String raw, double x, double y) =>
    CodeDetection(raw: raw, format: 'EAN_13', quad: box(x, y));

CodeDetection dm(String raw, double x, double y) => CodeDetection(
  raw: raw,
  format: 'DATA_MATRIX',
  quad: box(x, y, w: 60, h: 60),
);

void main() {
  final t0 = DateTime(2026, 11, 28, 10);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('Data Matrix is ready on the first frame, barcodes on the third', () {
    final tracker = ScanTracker();
    final first = tracker.update([dm('A', 10, 10), ean('560', 200, 10)], at(0));
    expect(first.map((t) => t.raw), ['A']);
    expect(
      tracker.update([dm('A', 12, 11), ean('560', 202, 12)], at(80)),
      isEmpty,
    );
    final third = tracker.update([ean('560', 203, 12)], at(160));
    expect(third.map((t) => t.raw), ['560']);
  });

  test('a different barcode read on top of a tracked one is ignored', () {
    final tracker = ScanTracker();
    tracker.update([ean('5601', 100, 100)], at(0));
    tracker.update([ean('5601', 102, 100)], at(80));
    final ready = tracker.update([
      ean('5601', 103, 101),
      ean('0960', 104, 102), // leitura errada no mesmo sítio
    ], at(160));
    expect(ready.map((t) => t.raw), ['5601']);
    expect(tracker.tracks.map((t) => t.raw), ['5601']);
  });

  test('several Data Matrix codes in one frame are tracked separately', () {
    final tracker = ScanTracker();
    final ready = tracker.update([
      dm('A', 10, 10),
      dm('B', 200, 10),
      dm('C', 10, 300),
    ], at(0));
    expect(ready.map((t) => t.raw).toSet(), {'A', 'B', 'C'});
    expect(tracker.tracks, hasLength(3));
  });

  test('two identical barcodes side by side are two boxes', () {
    final tracker = ScanTracker();
    tracker.update([ean('560', 10, 10), ean('560', 10, 300)], at(0));
    tracker.update([ean('560', 11, 11), ean('560', 11, 301)], at(40));
    final ready = tracker.update([
      ean('560', 12, 12),
      ean('560', 12, 302),
    ], at(80));
    expect(ready, hasLength(2));
    expect(tracker.visibleWithRaw('560'), hasLength(2));
  });

  test('a code that flickers out and back keeps its state', () {
    final tracker = ScanTracker();
    tracker.update([ean('560', 10, 10)], at(0));
    tracker.update([ean('560', 10, 10)], at(40));
    final ready = tracker.update([ean('560', 10, 10)], at(80));
    tracker.setStatus(ready, TrackedCodeStatus.counted, now: at(80));
    tracker.update([], at(700)); // perdido
    expect(tracker.tracks, isEmpty);
    final again = tracker.update([ean('560', 14, 12)], at(900));
    expect(again, isEmpty, reason: 'não volta a ser contado');
    expect(tracker.tracks.single.status, TrackedCodeStatus.counted);
  });

  test('the same barcode far away after a while is a new box', () {
    final tracker = ScanTracker();
    tracker.update([ean('560', 10, 10)], at(0));
    tracker.update([ean('560', 10, 10)], at(40));
    tracker.update([ean('560', 10, 10)], at(80));
    tracker.update([], at(700));
    tracker.update([], at(2500)); // esquecido
    tracker.update([ean('560', 10, 10)], at(2600));
    tracker.update([ean('560', 10, 10)], at(2640));
    expect(tracker.update([ean('560', 10, 10)], at(2680)), hasLength(1));
  });

  test('a linear scan line gets a visible frame', () {
    final quad = normalizeQuad([
      const Offset(0, 50),
      const Offset(200, 50),
      const Offset(200, 50),
      const Offset(0, 50),
    ], linear: true)!;
    expect((quad[3] - quad[0]).distance, closeTo(64, 0.1));
    expect(quadCenter(quad), const Offset(100, 50));
  });

  test('the same code read twice at the same spot is one box', () {
    final tracker = ScanTracker();
    for (var i = 0; i < 3; i++) {
      tracker.update([ean('560', 100, 100), ean('560', 108, 104)], at(i * 40));
    }
    expect(tracker.visibleWithRaw('560'), hasLength(1));
  });

  test('identical barcodes close together stay two boxes', () {
    final tracker = ScanTracker();
    // Duas caixas iguais a 90 px; em cada imagem só uma é lida.
    for (var i = 0; i < 6; i++) {
      final x = i.isEven ? 100.0 : 190.0;
      tracker.update([
        CodeDetection(
          raw: '560',
          format: 'EAN_13',
          quad: box(x, 100, w: 60, h: 24),
        ),
      ], at(i * 40));
    }
    expect(tracker.visibleWithRaw('560'), hasLength(2));
  });

  test('a box skipped (no CNP) is offered again when it comes back', () {
    final tracker = ScanTracker();
    final first = tracker.update([dm('A', 10, 10)], at(0));
    expect(first, hasLength(1));
    tracker.setStatus(first, TrackedCodeStatus.skipped);
    // Logo a seguir, ainda à vista: espera um momento.
    expect(tracker.update([dm('A', 11, 10)], at(80)), isEmpty);
    // Sai da câmara e volta logo ao mesmo sítio: volta a perguntar.
    tracker.update([], at(700));
    final again = tracker.update([dm('A', 11, 10)], at(900));
    expect(again.map((t) => t.raw), ['A']);
  });

  test('a skipped box still in view is offered again after a moment', () {
    final tracker = ScanTracker();
    final first = tracker.update([dm('B', 10, 10)], at(0));
    tracker.setStatus(first, TrackedCodeStatus.skipped, now: at(0));
    expect(tracker.update([dm('B', 10, 10)], at(1000)), isEmpty);
    final again = tracker.update([dm('B', 10, 10)], at(2100));
    expect(again.map((t) => t.raw), ['B']);
  });
}
