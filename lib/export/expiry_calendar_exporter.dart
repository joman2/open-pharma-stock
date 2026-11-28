import 'dart:convert';

import '../features/inventory/domain/models.dart';

enum CalendarRepeat { never, every1Day, every3Days, every7Days }

class ExpiryCalendarExporter {
  const ExpiryCalendarExporter();

  String build({
    required List<InventorySession> sessions,
    required List<ScanEvent> events,
    DateTime? now,
    int daysBefore = 0,
    CalendarRepeat repeat = CalendarRepeat.never,
  }) {
    final today = _day(now ?? DateTime.now());
    final sessionNames = {for (final s in sessions) s.id: s.name};
    final groups = <String, ScanEvent>{};
    for (final event in events) {
      if (event.isDeleted || event.expiry == null) continue;
      final key = jsonEncode([
        event.sessionId,
        event.productCode,
        event.lot ?? '',
        _date(_day(event.expiry!)),
      ]);
      groups[key] = event;
    }
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//OpenPharmaStock//PT',
    ];
    for (final key in groups.keys.toList()..sort()) {
      final entry = MapEntry(key, groups[key]!);
      final event = entry.value;
      final expiry = _day(event.expiry!);
      final firstDay = DateTime(
        expiry.year,
        expiry.month,
        expiry.day - daysBefore,
      );
      final step = switch (repeat) {
        CalendarRepeat.never => 0,
        CalendarRepeat.every1Day => 1,
        CalendarRepeat.every3Days => 3,
        CalendarRepeat.every7Days => 7,
      };
      final reminderDays = <DateTime>{expiry};
      if (step == 0) {
        reminderDays.add(firstDay);
      } else {
        for (var offset = 0; ; offset += step) {
          final day = DateTime(
            firstDay.year,
            firstDay.month,
            firstDay.day + offset,
          );
          if (day.isAfter(expiry)) break;
          reminderDays.add(day);
        }
      }
      for (final day in reminderDays.toList()..sort()) {
        if (!day.isBefore(today)) {
          final stamp = now ?? DateTime.now();
          final dt = _date(day);
          final uid = base64Url
              .encode(utf8.encode('${entry.key}|$dt'))
              .replaceAll('=', '');
          lines.addAll([
            'BEGIN:VEVENT',
            'UID:$uid',
            'DTSTAMP:${_utc(stamp)}',
            'DTSTART:${dt}T090000',
            'DTEND:${dt}T090500',
            'SUMMARY:${_escape('Validade ${event.productCode}')}',
            'DESCRIPTION:${_escape(sessionNames[event.sessionId] ?? '')}',
            'BEGIN:VALARM',
            'ACTION:DISPLAY',
            'TRIGGER:PT0S',
            'DESCRIPTION:${_escape('Validade ${event.productCode}')}',
            'END:VALARM',
            'END:VEVENT',
          ]);
        }
      }
    }
    lines.add('END:VCALENDAR');
    return '${lines.expand(_fold).join('\r\n')}\r\n';
  }

  DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}${value.month.toString().padLeft(2, '0')}${value.day.toString().padLeft(2, '0')}';
  String _utc(DateTime value) {
    final utc = value.toUtc();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  }

  String _escape(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll(';', '\\;')
      .replaceAll(',', '\\,')
      .replaceAll('\r\n', '\\n')
      .replaceAll('\r', '\\n')
      .replaceAll('\n', '\\n');

  Iterable<String> _fold(String line) sync* {
    var bytes = 0;
    var limit = 75;
    var buffer = StringBuffer();
    for (final rune in line.runes) {
      final character = String.fromCharCode(rune);
      final length = utf8.encode(character).length;
      if (bytes + length > limit && buffer.isNotEmpty) {
        yield buffer.toString();
        buffer = StringBuffer(' ');
        bytes = 1;
        limit = 75;
      }
      buffer.write(character);
      bytes += length;
    }
    yield buffer.toString();
  }
}
