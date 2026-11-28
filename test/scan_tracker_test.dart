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

  test('Data Matrix is ready on the first frame, barcodes on the second', () {
    final tracker = ScanTracker();
    final first = tracker.update([dm('A', 10, 10), ean('560', 200, 10)], at(0));
    expect(first.map((t) => t.raw), ['A']);
    final second = tracker.update([
      dm('A', 12, 11),
      ean('560', 202, 12),
    ], at(80));
    expect(second.map((t) => t.raw), ['560']);
    expect(tracker.update([dm('A', 12, 11)], at(160)), isEmpty);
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
    tracker.update([ean('560', 10, 10)], at(80));
    tracker.update([], at(700));
    tracker.update([], at(2500)); // esquecido
    tracker.update([ean('560', 10, 10)], at(2600));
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
}
