import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../export/file_profile.dart';
import '../../scanner/scanner_engine.dart';

enum DuplicateCodeAction { ignore, countPlusOne }

enum ExportPreference { csv, json, txt, sifarma }

/// Quando perguntar "quantas embalagens?" num código de barras (que não
/// distingue caixas): logo na 1.ª leitura, só quando o produto se repete,
/// ou nunca (conta 1 por leitura).
enum BarcodeQuantityPrompt { always, fromSecond, never }

@immutable
class AppSettingsState {
  const AppSettingsState({
    this.themeMode = ThemeMode.system,
    this.preferredScanMode = ScanMode.dataMatrix,
    this.openScannerOnSessionEntry = false,
    this.scannerDrawerExtent = 0.45,
    this.autoTorch = false,
    this.barcodeRepeatIntervalSeconds = 5,
    this.barcodeQuantityPromptByDefault = false,
    this.duplicateCodeAction = DuplicateCodeAction.ignore,
    this.barcodeQuantityPrompt = BarcodeQuantityPrompt.always,
    this.vibrateOnRead = false,
    this.saveReadPhotos = false,
    this.soundOnRead = true,
    this.exportPreference = ExportPreference.sifarma,
    this.previewBeforeSaving = true,
    this.customTxtTemplate = defaultCustomTxtTemplate,
    this.sifarmaProfile = FileProfile.sifarma,
    this.fileProfiles = FileProfile.defaultProfiles,
    this.selectedFileProfileId = '',
    this.expiryAlertsEnabled = true,
    this.expiryAlertDays = 30,
    this.calendarReminderDaysBefore = 0,
    this.calendarReminderRepeat = 'never',
    this.hasSeenAnyTour = false,
    this.tourAutoStartEnabled = true,
    this.lastCompletedTourVersion,
    this.lastDismissedTourVersion,
  });

  static const currentTourVersion = 3;

  static const defaultCustomTxtTemplate =
      'Inventário: {{sessao}}\n'
      'Data: {{data}}\n'
      'Código: {{codigo}}\n'
      'Quantidade: {{quantidade}}\n'
      'Lote: {{lote}}\n'
      'Validade: {{validade}}\n'
      'Nome: {{nome}}';

  final ThemeMode themeMode;
  final ScanMode preferredScanMode;
  final bool openScannerOnSessionEntry;
  final double scannerDrawerExtent;
  final bool autoTorch;
  final int barcodeRepeatIntervalSeconds;
  final bool barcodeQuantityPromptByDefault;
  final DuplicateCodeAction duplicateCodeAction;
  final BarcodeQuantityPrompt barcodeQuantityPrompt;
  final bool vibrateOnRead;

  /// Modo de verificação: guarda uma foto pequena e os códigos à vista em
  /// cada leitura, para saber depois que caixa foi.
  final bool saveReadPhotos;
  final bool soundOnRead;
  final ExportPreference exportPreference;
  final bool previewBeforeSaving;
  final String customTxtTemplate;
  final FileProfile sifarmaProfile;
  final List<FileProfile> fileProfiles;
  final String selectedFileProfileId;

  FileProfile get selectedFileProfile => fileProfiles.isEmpty
      ? FileProfile.fallback
      : fileProfiles.firstWhere(
          (p) => p.id == selectedFileProfileId,
          orElse: () => fileProfiles.first,
        );
  final bool expiryAlertsEnabled;
  final int expiryAlertDays;
  final int calendarReminderDaysBefore;
  final String calendarReminderRepeat;
  final bool hasSeenAnyTour;
  final bool tourAutoStartEnabled;
  final int? lastCompletedTourVersion;
  final int? lastDismissedTourVersion;

  bool get shouldAutoStartTour {
    if (!tourAutoStartEnabled) {
      return false;
    }
    if (lastCompletedTourVersion == currentTourVersion) {
      return false;
    }
    if (lastDismissedTourVersion == currentTourVersion) {
      return false;
    }
    return true;
  }

  AppSettingsState copyWith({
    ThemeMode? themeMode,
    ScanMode? preferredScanMode,
    bool? openScannerOnSessionEntry,
    double? scannerDrawerExtent,
    bool? autoTorch,
    int? barcodeRepeatIntervalSeconds,
    bool? barcodeQuantityPromptByDefault,
    DuplicateCodeAction? duplicateCodeAction,
    BarcodeQuantityPrompt? barcodeQuantityPrompt,
    bool? vibrateOnRead,
    bool? saveReadPhotos,
    bool? soundOnRead,
    ExportPreference? exportPreference,
    bool? previewBeforeSaving,
    String? customTxtTemplate,
    FileProfile? sifarmaProfile,
    List<FileProfile>? fileProfiles,
    String? selectedFileProfileId,
    bool? expiryAlertsEnabled,
    int? expiryAlertDays,
    int? calendarReminderDaysBefore,
    String? calendarReminderRepeat,
    bool? hasSeenAnyTour,
    bool? tourAutoStartEnabled,
    int? lastCompletedTourVersion,
    bool clearLastCompletedTourVersion = false,
    int? lastDismissedTourVersion,
    bool clearLastDismissedTourVersion = false,
  }) {
    return AppSettingsState(
      themeMode: themeMode ?? this.themeMode,
      preferredScanMode: preferredScanMode ?? this.preferredScanMode,
      openScannerOnSessionEntry:
          openScannerOnSessionEntry ?? this.openScannerOnSessionEntry,
      scannerDrawerExtent: scannerDrawerExtent ?? this.scannerDrawerExtent,
      autoTorch: autoTorch ?? this.autoTorch,
      barcodeRepeatIntervalSeconds:
          barcodeRepeatIntervalSeconds ?? this.barcodeRepeatIntervalSeconds,
      barcodeQuantityPromptByDefault:
          barcodeQuantityPromptByDefault ?? this.barcodeQuantityPromptByDefault,
      duplicateCodeAction: duplicateCodeAction ?? this.duplicateCodeAction,
      barcodeQuantityPrompt:
          barcodeQuantityPrompt ?? this.barcodeQuantityPrompt,
      vibrateOnRead: vibrateOnRead ?? this.vibrateOnRead,
      saveReadPhotos: saveReadPhotos ?? this.saveReadPhotos,
      soundOnRead: soundOnRead ?? this.soundOnRead,
      exportPreference: exportPreference ?? this.exportPreference,
      previewBeforeSaving: previewBeforeSaving ?? this.previewBeforeSaving,
      customTxtTemplate: customTxtTemplate ?? this.customTxtTemplate,
      sifarmaProfile: sifarmaProfile ?? this.sifarmaProfile,
      fileProfiles: fileProfiles ?? this.fileProfiles,
      selectedFileProfileId:
          selectedFileProfileId ?? this.selectedFileProfileId,
      expiryAlertsEnabled: expiryAlertsEnabled ?? this.expiryAlertsEnabled,
      expiryAlertDays: expiryAlertDays ?? this.expiryAlertDays,
      calendarReminderDaysBefore:
          calendarReminderDaysBefore ?? this.calendarReminderDaysBefore,
      calendarReminderRepeat:
          calendarReminderRepeat ?? this.calendarReminderRepeat,
      hasSeenAnyTour: hasSeenAnyTour ?? this.hasSeenAnyTour,
      tourAutoStartEnabled: tourAutoStartEnabled ?? this.tourAutoStartEnabled,
      lastCompletedTourVersion: clearLastCompletedTourVersion
          ? null
          : (lastCompletedTourVersion ?? this.lastCompletedTourVersion),
      lastDismissedTourVersion: clearLastDismissedTourVersion
          ? null
          : (lastDismissedTourVersion ?? this.lastDismissedTourVersion),
    );
  }
}

class AppSettingsController extends ValueNotifier<AppSettingsState> {
  AppSettingsController({required SharedPreferences preferences})
    : _preferences = preferences,
      super(_loadInitialState(preferences));

  static const _themeModeKey = 'app.theme_mode';
  static const _preferredScanModeKey = 'scanner.preferred_mode';
  static const _openScannerOnEntryKey = 'scanner.open_on_session_entry';
  static const _scannerDrawerExtentKey = 'scanner.drawer_extent';
  static const _autoTorchKey = 'scanner.auto_torch';
  static const _barcodeRepeatIntervalKey =
      'scanner.barcode_repeat_interval_seconds';
  static const _barcodeQuantityPromptByDefaultKey =
      'scanner.barcode_quantity_prompt_by_default';
  static const _duplicateCodeActionKey = 'scanner.duplicate_action';
  static const _barcodeQuantityPromptKey = 'scanner.barcode_quantity_prompt';
  static const _vibrateOnReadKey = 'scanner.vibrate_on_read';
  static const _saveReadPhotosKey = 'scanner.save_read_photos';
  static const _soundOnReadKey = 'scanner.sound_on_read';
  // v2: o Sifarma passou a ser o formato por defeito.
  static const _exportPreferenceKey = 'export.preference_v2';
  static const _previewBeforeSavingKey = 'export.preview_before_saving';
  static const _customTxtTemplateKey = 'export.custom_txt_template';
  // v2: o padrão passou a 7 dígitos (CNP); ignora o antigo 13 guardado.
  static const _sifarmaProfileKey = 'export.sifarma_format_v2';
  static const _fileProfilesKey = 'export.file_profiles';
  static const _selectedFileProfileKey = 'export.file_profile_selected';
  static const _expiryAlertsEnabledKey = 'validation.expiry_alerts_enabled';
  static const _expiryAlertDaysKey = 'validation.expiry_alert_days';
  static const _calendarReminderDaysBeforeKey = 'calendar.reminder_days_before';
  static const _calendarReminderRepeatKey = 'calendar.reminder_repeat';
  static const _hasSeenAnyTourKey = 'tour.has_seen_any_tour';
  static const _tourAutoStartEnabledKey = 'tour.auto_start_enabled';
  static const _lastCompletedTourVersionKey = 'tour.last_completed_version';
  static const _lastDismissedTourVersionKey = 'tour.last_dismissed_version';

  final SharedPreferences _preferences;

  static AppSettingsState _loadInitialState(SharedPreferences preferences) {
    return AppSettingsState(
      themeMode: _themeModeFromString(preferences.getString(_themeModeKey)),
      preferredScanMode: _scanModeFromString(
        preferences.getString(_preferredScanModeKey),
      ),
      openScannerOnSessionEntry:
          preferences.getBool(_openScannerOnEntryKey) ?? false,
      scannerDrawerExtent: _sanitizeScannerDrawerExtent(
        preferences.getDouble(_scannerDrawerExtentKey),
      ),
      autoTorch: preferences.getBool(_autoTorchKey) ?? false,
      barcodeRepeatIntervalSeconds: _sanitizeBarcodeRepeatInterval(
        preferences.getInt(_barcodeRepeatIntervalKey),
      ),
      barcodeQuantityPromptByDefault:
          preferences.getBool(_barcodeQuantityPromptByDefaultKey) ?? false,
      duplicateCodeAction: _duplicateCodeActionFromString(
        preferences.getString(_duplicateCodeActionKey),
      ),
      barcodeQuantityPrompt: BarcodeQuantityPrompt.values.firstWhere(
        (v) => v.name == preferences.getString(_barcodeQuantityPromptKey),
        orElse: () => BarcodeQuantityPrompt.always,
      ),
      vibrateOnRead: preferences.getBool(_vibrateOnReadKey) ?? false,
      saveReadPhotos: preferences.getBool(_saveReadPhotosKey) ?? false,
      soundOnRead: preferences.getBool(_soundOnReadKey) ?? true,
      exportPreference: _exportPreferenceFromString(
        preferences.getString(_exportPreferenceKey),
      ),
      previewBeforeSaving: preferences.getBool(_previewBeforeSavingKey) ?? true,
      customTxtTemplate:
          preferences.getString(_customTxtTemplateKey) ??
          AppSettingsState.defaultCustomTxtTemplate,
      sifarmaProfile: FileProfile.decode(
        preferences.getString(_sifarmaProfileKey),
        FileProfile.sifarma,
      ).copyWith(separator: ''),
      fileProfiles: FileProfile.decodeList(
        preferences.getString(_fileProfilesKey),
      ),
      selectedFileProfileId:
          preferences.getString(_selectedFileProfileKey) ?? '',
      expiryAlertsEnabled: preferences.getBool(_expiryAlertsEnabledKey) ?? true,
      expiryAlertDays: preferences.getInt(_expiryAlertDaysKey) ?? 30,
      calendarReminderDaysBefore: _sanitizeCalendarDaysBefore(
        preferences.getInt(_calendarReminderDaysBeforeKey),
      ),
      calendarReminderRepeat: _calendarReminderRepeatFromString(
        preferences.getString(_calendarReminderRepeatKey),
      ),
      hasSeenAnyTour: preferences.getBool(_hasSeenAnyTourKey) ?? false,
      tourAutoStartEnabled:
          preferences.getBool(_tourAutoStartEnabledKey) ?? true,
      lastCompletedTourVersion: preferences.getInt(
        _lastCompletedTourVersionKey,
      ),
      lastDismissedTourVersion: preferences.getInt(
        _lastDismissedTourVersionKey,
      ),
    );
  }

  Future<void> setThemeMode(ThemeMode themeMode) async {
    value = value.copyWith(themeMode: themeMode);
    await _preferences.setString(_themeModeKey, themeMode.name);
  }

  Future<void> setPreferredScanMode(ScanMode mode) async {
    value = value.copyWith(preferredScanMode: mode);
    await _preferences.setString(_preferredScanModeKey, mode.name);
  }

  Future<void> setOpenScannerOnSessionEntry(bool enabled) async {
    value = value.copyWith(openScannerOnSessionEntry: enabled);
    await _preferences.setBool(_openScannerOnEntryKey, enabled);
  }

  Future<void> setScannerDrawerExtent(double extent) async {
    final sanitized = _sanitizeScannerDrawerExtent(extent);
    value = value.copyWith(scannerDrawerExtent: sanitized);
    await _preferences.setDouble(_scannerDrawerExtentKey, sanitized);
  }

  Future<void> setAutoTorch(bool enabled) async {
    value = value.copyWith(autoTorch: enabled);
    await _preferences.setBool(_autoTorchKey, enabled);
  }

  Future<void> setBarcodeRepeatIntervalSeconds(int seconds) async {
    final sanitized = _sanitizeBarcodeRepeatInterval(seconds);
    value = value.copyWith(barcodeRepeatIntervalSeconds: sanitized);
    await _preferences.setInt(_barcodeRepeatIntervalKey, sanitized);
  }

  Future<void> setBarcodeQuantityPromptByDefault(bool enabled) async {
    value = value.copyWith(barcodeQuantityPromptByDefault: enabled);
    await _preferences.setBool(_barcodeQuantityPromptByDefaultKey, enabled);
  }

  Future<void> setDuplicateCodeAction(DuplicateCodeAction action) async {
    value = value.copyWith(duplicateCodeAction: action);
    await _preferences.setString(_duplicateCodeActionKey, action.name);
  }

  Future<void> setBarcodeQuantityPrompt(BarcodeQuantityPrompt mode) async {
    value = value.copyWith(barcodeQuantityPrompt: mode);
    await _preferences.setString(_barcodeQuantityPromptKey, mode.name);
  }

  Future<void> setVibrateOnRead(bool enabled) async {
    value = value.copyWith(vibrateOnRead: enabled);
    await _preferences.setBool(_vibrateOnReadKey, enabled);
  }

  Future<void> setSaveReadPhotos(bool enabled) async {
    value = value.copyWith(saveReadPhotos: enabled);
    await _preferences.setBool(_saveReadPhotosKey, enabled);
  }

  Future<void> setSoundOnRead(bool enabled) async {
    value = value.copyWith(soundOnRead: enabled);
    await _preferences.setBool(_soundOnReadKey, enabled);
  }

  Future<void> setExportPreference(ExportPreference preference) async {
    value = value.copyWith(exportPreference: preference);
    await _preferences.setString(_exportPreferenceKey, preference.name);
  }

  Future<void> setPreviewBeforeSaving(bool enabled) async {
    value = value.copyWith(previewBeforeSaving: enabled);
    await _preferences.setBool(_previewBeforeSavingKey, enabled);
  }

  Future<void> setCustomTxtTemplate(String template) async {
    value = value.copyWith(customTxtTemplate: template);
    await _preferences.setString(_customTxtTemplateKey, template);
  }

  /// Dígitos do código/quantidade do formato Sifarma (persistentes).
  Future<void> setSifarmaProfile(FileProfile profile) async {
    profile = profile.copyWith(separator: '');
    value = value.copyWith(sifarmaProfile: profile);
    await _preferences.setString(
      _sifarmaProfileKey,
      FileProfile.encode(profile),
    );
  }

  /// Cria ou atualiza um perfil de ficheiro e passa a usá-lo.
  Future<void> saveFileProfile(FileProfile profile) async {
    final profiles = [...value.fileProfiles];
    final index = profiles.indexWhere((p) => p.id == profile.id);
    if (index >= 0) {
      profiles[index] = profile;
    } else {
      profiles.add(profile);
    }
    value = value.copyWith(
      fileProfiles: List.unmodifiable(profiles),
      selectedFileProfileId: profile.id,
    );
    await _preferences.setString(
      _fileProfilesKey,
      FileProfile.encodeList(profiles),
    );
    await _preferences.setString(_selectedFileProfileKey, profile.id);
  }

  /// Apaga um perfil (pode ficar sem nenhum).
  Future<void> deleteFileProfile(String id) async {
    final profiles = value.fileProfiles.where((p) => p.id != id).toList();
    final selected = value.selectedFileProfileId == id
        ? (profiles.isEmpty ? '' : profiles.first.id)
        : value.selectedFileProfileId;
    value = value.copyWith(
      fileProfiles: List.unmodifiable(profiles),
      selectedFileProfileId: selected,
    );
    await _preferences.setString(
      _fileProfilesKey,
      FileProfile.encodeList(profiles),
    );
    await _preferences.setString(_selectedFileProfileKey, selected);
  }

  Future<void> selectFileProfile(String id) async {
    value = value.copyWith(selectedFileProfileId: id);
    await _preferences.setString(_selectedFileProfileKey, id);
  }

  Future<void> setExpiryAlertsEnabled(bool enabled) async {
    value = value.copyWith(expiryAlertsEnabled: enabled);
    await _preferences.setBool(_expiryAlertsEnabledKey, enabled);
  }

  Future<void> setExpiryAlertDays(int days) async {
    value = value.copyWith(expiryAlertDays: days);
    await _preferences.setInt(_expiryAlertDaysKey, days);
  }

  Future<void> setCalendarReminderDaysBefore(int days) async {
    final sanitized = _sanitizeCalendarDaysBefore(days);
    value = value.copyWith(calendarReminderDaysBefore: sanitized);
    await _preferences.setInt(_calendarReminderDaysBeforeKey, sanitized);
  }

  Future<void> setCalendarReminderRepeat(String repeat) async {
    final sanitized = _calendarReminderRepeatFromString(repeat);
    value = value.copyWith(calendarReminderRepeat: sanitized);
    await _preferences.setString(_calendarReminderRepeatKey, sanitized);
  }

  Future<void> setTourAutoStartEnabled(bool enabled) async {
    value = value.copyWith(tourAutoStartEnabled: enabled);
    await _preferences.setBool(_tourAutoStartEnabledKey, enabled);
  }

  Future<void> markTourCompleted({
    int version = AppSettingsState.currentTourVersion,
  }) async {
    value = value.copyWith(
      hasSeenAnyTour: true,
      lastCompletedTourVersion: version,
      clearLastDismissedTourVersion: true,
    );
    await _preferences.setBool(_hasSeenAnyTourKey, true);
    await _preferences.setInt(_lastCompletedTourVersionKey, version);
    await _preferences.remove(_lastDismissedTourVersionKey);
  }

  Future<void> markTourDismissed({
    int version = AppSettingsState.currentTourVersion,
  }) async {
    value = value.copyWith(
      hasSeenAnyTour: true,
      lastDismissedTourVersion: version,
    );
    await _preferences.setBool(_hasSeenAnyTourKey, true);
    await _preferences.setInt(_lastDismissedTourVersionKey, version);
  }

  Map<String, Object?> exportAllPreferences() {
    final exported = <String, Object?>{};
    for (final key in _preferences.getKeys()) {
      final raw = _preferences.get(key);
      if (raw == null) {
        continue;
      }
      if (raw is bool) {
        exported[key] = {'type': 'bool', 'value': raw};
        continue;
      }
      if (raw is int) {
        exported[key] = {'type': 'int', 'value': raw};
        continue;
      }
      if (raw is double) {
        exported[key] = {'type': 'double', 'value': raw};
        continue;
      }
      if (raw is String) {
        exported[key] = {'type': 'string', 'value': raw};
        continue;
      }
      if (raw is List<String>) {
        exported[key] = {'type': 'stringList', 'value': raw};
      }
    }
    return exported;
  }

  Future<void> restoreAllPreferences(Map<String, Object?> exported) async {
    for (final key in _preferences.getKeys()) {
      await _preferences.remove(key);
    }
    for (final entry in exported.entries) {
      final payload = entry.value;
      if (payload is! Map) {
        continue;
      }
      final type = payload['type'];
      final value = payload['value'];
      if (type == 'bool' && value is bool) {
        await _preferences.setBool(entry.key, value);
        continue;
      }
      if (type == 'int' && value is int) {
        await _preferences.setInt(entry.key, value);
        continue;
      }
      if (type == 'double' && value is num) {
        await _preferences.setDouble(entry.key, value.toDouble());
        continue;
      }
      if (type == 'string' && value is String) {
        await _preferences.setString(entry.key, value);
        continue;
      }
      if (type == 'stringList') {
        final strings = switch (value) {
          final List<String> list => list,
          final List<dynamic> list => list.map((item) => '$item').toList(),
          _ => null,
        };
        if (strings != null) {
          await _preferences.setStringList(entry.key, strings);
        }
      }
    }
    reloadFromPreferences();
  }

  void reloadFromPreferences() {
    value = _loadInitialState(_preferences);
  }

  static ThemeMode _themeModeFromString(String? value) {
    switch (value) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  static ScanMode _scanModeFromString(String? value) {
    switch (value) {
      case 'barcodes':
        return ScanMode.barcodes;
      case 'dataMatrix':
      default:
        return ScanMode.dataMatrix;
    }
  }

  static int _sanitizeBarcodeRepeatInterval(int? value) =>
      (value ?? 5).clamp(1, 30);

  static double _sanitizeScannerDrawerExtent(double? value) =>
      (value ?? 0.45).clamp(0.18, 0.82);

  static int _sanitizeCalendarDaysBefore(int? value) {
    const allowed = {0, 1, 3, 7, 14, 30, 60, 90};
    return allowed.contains(value) ? value! : 0;
  }

  static String _calendarReminderRepeatFromString(String? value) =>
      switch (value) {
        'every1Day' || 'every3Days' || 'every7Days' || 'never' => value!,
        _ => 'never',
      };

  static DuplicateCodeAction _duplicateCodeActionFromString(String? value) {
    switch (value) {
      case 'countPlusOne':
        return DuplicateCodeAction.countPlusOne;
      case 'ignore':
      default:
        return DuplicateCodeAction.ignore;
    }
  }

  static ExportPreference _exportPreferenceFromString(String? value) {
    switch (value) {
      case 'json':
        return ExportPreference.json;
      case 'sifarma':
        return ExportPreference.sifarma;
      case 'txtSimple':
      case 'txtDetailed':
      case 'txtCustom':
      case 'txt':
        return ExportPreference.txt;
      case 'csv':
        return ExportPreference.csv;
      default:
        return ExportPreference.sifarma;
    }
  }
}
