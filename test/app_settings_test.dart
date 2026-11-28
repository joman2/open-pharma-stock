import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/app/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('barcode interval defaults to five seconds and persists', () async {
    SharedPreferences.setMockInitialValues({});
    var preferences = await SharedPreferences.getInstance();
    var settings = AppSettingsController(preferences: preferences);
    expect(settings.value.barcodeRepeatIntervalSeconds, 5);
    await settings.setBarcodeRepeatIntervalSeconds(15);
    preferences = await SharedPreferences.getInstance();
    settings = AppSettingsController(preferences: preferences);
    expect(settings.value.barcodeRepeatIntervalSeconds, 15);
  });

  test('barcode interval is sanitized on load and write', () async {
    SharedPreferences.setMockInitialValues({
      'scanner.barcode_repeat_interval_seconds': 99,
    });
    var preferences = await SharedPreferences.getInstance();
    var settings = AppSettingsController(preferences: preferences);
    expect(settings.value.barcodeRepeatIntervalSeconds, 30);
    await settings.setBarcodeRepeatIntervalSeconds(0);
    expect(settings.value.barcodeRepeatIntervalSeconds, 1);
  });

  test('calendar preferences accept only the documented values', () async {
    SharedPreferences.setMockInitialValues({
      'calendar.reminder_days_before': 2,
      'calendar.reminder_repeat': 'unsupported',
    });
    final settings = AppSettingsController(
      preferences: await SharedPreferences.getInstance(),
    );
    expect(settings.value.calendarReminderDaysBefore, 0);
    expect(settings.value.calendarReminderRepeat, 'never');
    await settings.setCalendarReminderDaysBefore(30);
    await settings.setCalendarReminderRepeat('every3Days');
    expect(settings.value.calendarReminderDaysBefore, 30);
    expect(settings.value.calendarReminderRepeat, 'every3Days');
  });
}
