import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/export/expiry_calendar_exporter.dart';
import 'package:open_pharma_stock/features/inventory/domain/models.dart';

void main() {
  final session = InventorySession(
    id: 'session',
    name: 'Armazém, A',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    barcodeQuantityPromptEnabled: false,
  );
  ScanEvent event({
    bool deleted = false,
    DateTime? expiry,
    String code = 'ABC',
  }) => ScanEvent(
    id: 'event',
    sessionId: session.id,
    productCode: code,
    codeType: 'dataMatrix',
    raw: '',
    serialNumber: null,
    lot: 'lote;1',
    expiry: expiry ?? DateTime(2026, 9, 12),
    createdAt: DateTime(2026),
    isDeleted: deleted,
  );
  String export({
    int days = 0,
    CalendarRepeat repeat = CalendarRepeat.never,
    List<ScanEvent>? events,
  }) => const ExpiryCalendarExporter().build(
    sessions: [session],
    events: events ?? [event()],
    now: DateTime(2026, 9, 10, 8),
    daysBefore: days,
    repeat: repeat,
  );

  test('exports day-zero reminder at local 09:00 with alarm', () {
    final value = export();
    expect(value, contains('DTSTART:20260912T090000'));
    expect(value, contains('DTEND:20260912T090500'));
    expect(value, contains('TRIGGER:PT0S'));
  });

  test('formats DTSTAMP without fractional seconds', () {
    final value = const ExpiryCalendarExporter().build(
      sessions: [session],
      events: [event()],
      now: DateTime.utc(2026, 9, 10, 8, 7, 6, 123, 456),
    );
    expect(value, contains('DTSTAMP:20260910T080706Z'));
  });

  test('exports lead reminder and repetition through expiry', () {
    final value = export(days: 3, repeat: CalendarRepeat.every1Day);
    expect(value, contains('DTSTART:20260910T090000'));
    expect(value, contains('DTSTART:20260912T090000'));
  });

  test('includes expiry when a repeat interval does not land on it', () {
    final value = export(days: 5, repeat: CalendarRepeat.every3Days);
    expect(value, contains('DTSTART:20260912T090000'));
  });

  test('deduplicates active scans and ignores deleted or unknown expiry', () {
    final unknown = ScanEvent(
      id: 'unknown',
      sessionId: session.id,
      productCode: 'X',
      codeType: 'x',
      raw: '',
      serialNumber: null,
      lot: null,
      expiry: null,
      createdAt: DateTime(2026),
      isDeleted: false,
    );
    final value = export(
      events: [event(), event(), event(deleted: true), unknown],
    );
    expect('BEGIN:VEVENT'.allMatches(value).length, 1);
  });

  test(
    'escapes unicode content, folds physical lines and keeps UIDs stable',
    () {
      final value = export(events: [event(code: 'Á,;\\ ${'界' * 30}')]);
      expect(value, contains('Á\\,\\;\\\\'));
      expect(
        value.split('\r\n').every((line) => utf8.encode(line).length <= 75),
        isTrue,
      );
      expect(
        RegExp(r'UID:([^\r\n]+)').firstMatch(value)!.group(1),
        RegExp(r'UID:([^\r\n]+)')
            .firstMatch(export(events: [event(code: 'Á,;\\ ${'界' * 30}')]))!
            .group(1),
      );
    },
  );
}
