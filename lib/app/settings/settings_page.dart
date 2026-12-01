import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:shared_preferences/shared_preferences.dart';
import '../ui/motion.dart';

import '../backup/app_backup_service.dart';
import '../pwa/install_service.dart';
import '../qa/app_qa_controller.dart';
import '../qa/app_qa_scope.dart';
import '../../features/medication_catalog/data/catalog_csv_importer.dart';
import '../../features/medication_catalog/domain/medication_catalog_repository.dart';
import '../../features/medication_catalog/domain/models.dart';
import '../../features/inventory/domain/inventory_repository.dart';
import '../../features/inventory/domain/models.dart';
import '../../export/cnp_links.dart';
import '../../export/expiry_calendar_exporter.dart';
import '../../export/file_profile.dart';
import '../../export/inventory_export_file_store.dart';
import '../../export/inventory_exporter.dart';
import '../../features/inventory/presentation/file_profile_editor.dart';
import '../../l10n/localized_text.dart';
import '../theme/app_theme.dart';
import '../tour/app_tour_scope.dart';
import '../tour/app_tour_state.dart';
import '../tour/app_tour_targets.dart';
import '../tour/tour_help_button.dart';
import 'app_settings.dart';
import 'settings_scope.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.backupService,
    required this.catalogImporter,
    required this.catalogRepository,
    this.inventoryRepository,
    this.pwaInstallService,
  });

  final AppBackupService backupService;
  final CatalogCsvImporter catalogImporter;
  final MedicationCatalogRepository catalogRepository;
  final InventoryRepository? inventoryRepository;
  final PwaInstallService? pwaInstallService;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  CatalogState? _catalogState;
  bool _loadingCatalogState = true;
  bool _importingCatalog = false;
  bool _exportingBackup = false;
  bool _importingBackup = false;
  AppQaController? _qaController;
  PwaInstallStatus? _pwaStatus;
  Timer? _pwaStatusTimer;
  bool _exportingCalendar = false;
  ({int count, int bytes})? _photoUsage;

  @override
  void initState() {
    super.initState();
    _refreshCatalogState();
    _refreshPhotoUsage();
    _refreshCnpCount();
    if (kIsWeb) {
      _refreshPwaStatus();
      _pwaStatusTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _refreshPwaStatus(),
      );
    }
  }

  Future<void> _refreshPwaStatus() async {
    final status = await (widget.pwaInstallService ?? createPwaInstallService())
        .status();
    if (!mounted || status == _pwaStatus) {
      return;
    }
    setState(() => _pwaStatus = status);
    if (status == PwaInstallStatus.installed) {
      _pwaStatusTimer?.cancel();
    }
  }

  Future<void> _installPwa() async {
    final service = widget.pwaInstallService ?? createPwaInstallService();
    final status = await service.prompt();
    if (!mounted) {
      return;
    }
    setState(() => _pwaStatus = status);
    if (status == PwaInstallStatus.manualBrowser ||
        status == PwaInstallStatus.manualIos) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Instalar open-pharma-stock'),
          content: Text(
            status == PwaInstallStatus.manualIos
                ? 'No Safari, toque em Partilhar e escolha Adicionar ao ecrã inicial.'
                : 'Numa janela normal do Chrome, abra o menu ⋮ e escolha Instalar app ou Adicionar ao ecrã inicial.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _exportCalendar(AppSettingsState settings) async {
    final repository = widget.inventoryRepository;
    if (repository == null || _exportingCalendar) return;
    setState(() => _exportingCalendar = true);
    try {
      final sessions = await repository.listSessions();
      final events = <ScanEvent>[];
      for (final session in sessions) {
        events.addAll(await repository.listEventsForSession(session.id));
      }
      final repeat = switch (settings.calendarReminderRepeat) {
        'every1Day' => CalendarRepeat.every1Day,
        'every3Days' => CalendarRepeat.every3Days,
        'every7Days' => CalendarRepeat.every7Days,
        _ => CalendarRepeat.never,
      };
      final content = const ExpiryCalendarExporter().build(
        sessions: sessions,
        events: events,
        daysBefore: settings.calendarReminderDaysBefore,
        repeat: repeat,
      );
      if (!content.contains('BEGIN:VEVENT')) {
        if (mounted) {
          _showMessage('Não há validades para exportar');
        }
        return;
      }
      await createInventoryExportFileStore().save(
        'open-pharma-stock-validades.ics',
        content,
        'text/calendar',
      );
      if (mounted) {
        _showMessage('Lembretes exportados. Abra o ficheiro no calendário.');
      }
    } catch (error) {
      if (mounted) {
        _showMessage('Falha ao exportar lembretes: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _exportingCalendar = false);
      }
    }
  }

  Future<void> _refreshPhotoUsage() async {
    final usage = await widget.inventoryRepository?.snapshotUsage();
    if (mounted) setState(() => _photoUsage = usage);
  }

  static String _photoUsageLabel(({int count, int bytes}) usage) {
    if (usage.count == 0) return 'Sem fotos guardadas';
    final size = usage.bytes >= 1024 * 1024
        ? '${(usage.bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '${(usage.bytes / 1024).ceil()} kB';
    return usage.count == 1 ? '1 foto · $size' : '${usage.count} fotos · $size';
  }

  /// As fotos servem para verificação: apagam-se todas de uma vez, sem
  /// mexer nas leituras nem nas contagens.
  Future<void> _deleteAllPhotos() async {
    final repository = widget.inventoryRepository;
    final usage = _photoUsage;
    if (repository == null || usage == null || usage.count == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Apagar todas as fotos?'),
        content: Text(
          '${_photoUsageLabel(usage)}. As leituras e as contagens ficam '
          'como estão.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Apagar fotos'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final deleted = await repository.deleteAllSnapshots();
    await _refreshPhotoUsage();
    if (mounted) {
      _showMessage(deleted == 1 ? '1 foto apagada' : '$deleted fotos apagadas');
    }
  }

  /// CNP escritos à mão neste telemóvel (null enquanto carrega).
  int? _cnpCount;

  Future<void> _refreshCnpCount() async {
    final links = CnpLinks(await SharedPreferences.getInstance());
    if (mounted) setState(() => _cnpCount = links.all.length);
  }

  /// Para recomeçar testes: esquece todos os CNP escritos à mão. As
  /// contagens ficam; os produtos voltam a pedir o CNP.
  Future<void> _deleteAllCnps() async {
    final count = _cnpCount ?? 0;
    if (count == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Apagar os CNP escritos?'),
        content: Text(
          '${count == 1 ? '1 CNP' : '$count CNP'}. As contagens ficam; os '
          'produtos voltam a pedir o CNP.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Apagar CNP'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final links = CnpLinks(await SharedPreferences.getInstance());
    final deleted = await links.clear();
    await _refreshCnpCount();
    if (mounted) {
      _showMessage(deleted == 1 ? '1 CNP apagado' : '$deleted CNP apagados');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextQaController = AppQaScope.maybeOf(context);
    if (_qaController == nextQaController) {
      return;
    }
    _qaController?.unregisterAction(AppQaActionId.settingsRefreshCatalogState);
    _qaController = nextQaController;
    _qaController?.registerAction(
      AppQaActionId.settingsRefreshCatalogState,
      (_) => _refreshCatalogState(),
    );
  }

  Future<void> _refreshCatalogState() async {
    final state = await widget.catalogRepository.getCatalogState();
    if (!mounted) {
      return;
    }
    setState(() {
      _catalogState = state;
      _loadingCatalogState = false;
    });
  }

  Future<void> _importCatalog() async {
    if (_importingCatalog) {
      return;
    }
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv'], mimeTypes: ['text/csv']),
      ],
    );
    if (file == null) {
      return;
    }

    setState(() {
      _importingCatalog = true;
    });
    try {
      final result = await widget.catalogImporter.importFile(file);
      await _refreshCatalogState();
      if (!mounted) {
        return;
      }
      final warningSuffix = result.warnings.isEmpty
          ? ''
          : context.trFormat(r' Avisos: $warning', {
              'warning': result.warnings.first,
            });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(
                r'CSV importado: $medicines medicamentos, $codes códigos.$warnings',
                {
                  'medicines': result.importedMedicationCount,
                  'codes': result.importedLookupCount,
                  'warnings': warningSuffix,
                },
              ),
            ),
          ),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(r'Falha ao importar CSV: $error', {
                'error': error,
              }),
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          _importingCatalog = false;
        });
      }
    }
  }

  Future<void> _exportBackup() async {
    if (_exportingBackup || _importingBackup) {
      return;
    }
    final timestamp = DateTime.now();
    final suggestedName =
        'open-pharma-stock-backup-'
        '${timestamp.year}'
        '${timestamp.month.toString().padLeft(2, '0')}'
        '${timestamp.day.toString().padLeft(2, '0')}-'
        '${timestamp.hour.toString().padLeft(2, '0')}'
        '${timestamp.minute.toString().padLeft(2, '0')}.opsbackup.json';
    String? exportPath;
    if (kIsWeb) {
      await widget.backupService.saveDownload(
        suggestedName,
        await widget.backupService.exportToText(),
      );
      return;
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      exportPath = suggestedName;
    } else {
      try {
        final location = await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Backup', extensions: ['json', 'opsbackup']),
          ],
        );
        exportPath = location?.path;
      } on UnsupportedError {
        final directory = await getDirectoryPath(
          confirmButtonText: 'Guardar backup aqui',
        );
        if (directory != null) {
          exportPath = '$directory/$suggestedName';
        }
      }
    }
    if (exportPath == null) {
      return;
    }

    setState(() {
      _exportingBackup = true;
    });
    try {
      final result = !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? await widget.backupService.exportNamedBackup(exportPath)
          : AppBackupExportResult(
              path: exportPath,
              summary: await widget.backupService.exportToPath(exportPath),
            );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(
                r'Backup exportado: $sessions inventários, $reads leituras, $medicines medicamentos. Local: $path',
                {
                  'sessions': result.summary.sessionCount,
                  'reads': result.summary.scanCount,
                  'medicines': result.summary.catalogEntryCount,
                  'path': result.path,
                },
              ),
            ),
          ),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(r'Falha ao exportar backup: $error', {
                'error': error,
              }),
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          _exportingBackup = false;
        });
      }
    }
  }

  Future<void> _importBackup() async {
    if (_exportingBackup || _importingBackup) {
      return;
    }
    final selectedPath = await _pickBackupPath();
    if (selectedPath == null || !mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          title: const Text('Importar backup'),
          content: const Text(
            'Os dados deste dispositivo serão substituídos pelos do ficheiro.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Importar'),
            ),
          ],
        );
      },
    );
    if (!mounted) {
      return;
    }
    if (confirmed != true) {
      return;
    }

    setState(() {
      _importingBackup = true;
    });
    try {
      final summary = await widget.backupService.importFromText(
        await XFile(selectedPath).readAsString(),
      );
      await _refreshCatalogState();
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(
                r'Backup importado: $sessions inventários, $reads leituras e $medicines medicamentos.',
                {
                  'sessions': summary.sessionCount,
                  'reads': summary.scanCount,
                  'medicines': summary.catalogEntryCount,
                },
              ),
            ),
          ),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(r'Falha ao importar backup: $error', {
                'error': error,
              }),
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          _importingBackup = false;
        });
      }
    }
  }

  Future<String?> _pickBackupPath() async {
    final candidates = await widget.backupService.findImportCandidates();
    if (!mounted) {
      return null;
    }
    if (candidates.isEmpty) {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Backup', extensions: ['json', 'opsbackup']),
        ],
      );
      return file?.path;
    }

    final chosen = await showAppBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              context.s(18),
              context.s(20),
              context.s(18),
              context.s(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Backups encontrados',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                SizedBox(height: context.s(12)),
                ...candidates.take(4).map((candidate) {
                  final date = candidate.modifiedAt;
                  final stamp =
                      '${date.day.toString().padLeft(2, '0')}/'
                      '${date.month.toString().padLeft(2, '0')}/'
                      '${date.year} '
                      '${date.hour.toString().padLeft(2, '0')}:'
                      '${date.minute.toString().padLeft(2, '0')}';
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(candidate.label),
                    subtitle: Text(candidate.path),
                    trailing: Text(stamp),
                    onTap: () => Navigator.of(context).pop(candidate.path),
                  );
                }),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Escolher outro ficheiro'),
                  trailing: const Icon(Icons.folder_open_outlined),
                  onTap: () => Navigator.of(context).pop('__pick__'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (chosen == '__pick__') {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Backup', extensions: ['json', 'opsbackup']),
        ],
      );
      return file?.path;
    }
    return chosen;
  }

  @override
  Widget build(BuildContext context) {
    final controller = SettingsScope.of(context);
    final tourController = AppTourScope.maybeOf(context);
    return ValueListenableBuilder<AppSettingsState>(
      valueListenable: controller,
      builder: (context, settings, child) {
        final sifarma = settings.sifarmaProfile;
        return Scaffold(
          body: SafeArea(
            child: ListView(
              // Constrói a página toda para o tutorial encontrar cada secção.
              cacheExtent: 4000,
              padding: EdgeInsets.fromLTRB(
                context.s(18),
                context.s(14),
                context.s(18),
                context.s(30),
              ),
              children: [
                _PageHeader(
                  title: 'Definições',
                  subtitle: 'Leitor, exportação e cópias',
                  trailing: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  action: const TourHelpButton(topic: AppTourTopic.settings),
                ),
                SizedBox(height: context.s(24)),
                if (kIsWeb && _pwaStatus != PwaInstallStatus.installed) ...[
                  _SettingsBlock(
                    children: [
                      _OptionRow(
                        icon: Icons.install_mobile_outlined,
                        title: 'Instalar app',
                        subtitle: _pwaStatus == PwaInstallStatus.manualIos
                            ? 'Safari: Partilhar › Ecrã inicial'
                            : 'Usar como app no telemóvel',
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _installPwa,
                      ),
                    ],
                  ),
                  SizedBox(height: context.s(24)),
                ],
                const _SectionTitle('Leitor'),
                SizedBox(height: context.s(10)),
                TourTargetAnchor(
                  targetId: AppTourTargetId.settingsReaderSection,
                  child: _SettingsBlock(
                    children: [
                      _OptionRow(
                        icon: Icons.timer_outlined,
                        title: 'Intervalo entre leituras iguais',
                        trailing: _SelectionPill(
                          '${settings.barcodeRepeatIntervalSeconds} s',
                        ),
                        onTap: () => _showBarcodeRepeatIntervalSheet(
                          context,
                          controller,
                          settings,
                        ),
                      ),
                      _ToggleRow(
                        icon: Icons.qr_code_scanner_rounded,
                        title: 'Abrir leitor ao entrar no inventário',
                        value: settings.openScannerOnSessionEntry,
                        onChanged: controller.setOpenScannerOnSessionEntry,
                      ),
                      _ToggleRow(
                        icon: Icons.flashlight_on_outlined,
                        title: 'Lanterna automática',
                        value: settings.autoTorch,
                        onChanged: controller.setAutoTorch,
                      ),
                      _ToggleRow(
                        icon: Icons.volume_up_outlined,
                        title: 'Som na leitura',
                        value: settings.soundOnRead,
                        onChanged: controller.setSoundOnRead,
                      ),
                      _ToggleRow(
                        icon: Icons.vibration_outlined,
                        title: 'Vibrar na leitura',
                        value: settings.vibrateOnRead,
                        onChanged: controller.setVibrateOnRead,
                      ),
                      _ToggleRow(
                        icon: Icons.photo_library_outlined,
                        title: 'Guardar foto de cada leitura',
                        value: settings.saveReadPhotos,
                        onChanged: controller.setSaveReadPhotos,
                      ),
                      if (widget.inventoryRepository != null &&
                          (settings.saveReadPhotos ||
                              (_photoUsage?.count ?? 0) > 0))
                        _OptionRow(
                          icon: Icons.delete_sweep_outlined,
                          title: 'Apagar fotos das leituras',
                          subtitle: _photoUsage == null
                              ? 'A contar…'
                              : _photoUsageLabel(_photoUsage!),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: (_photoUsage?.count ?? 0) > 0
                              ? _deleteAllPhotos
                              : null,
                        ),
                      _OptionRow(
                        icon: Icons.pin_outlined,
                        title: 'Apagar CNP escritos',
                        subtitle: _cnpCount == null
                            ? 'A contar…'
                            : _cnpCount == 1
                            ? '1 CNP'
                            : '$_cnpCount CNP',
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: (_cnpCount ?? 0) > 0 ? _deleteAllCnps : null,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: context.s(24)),
                const _SectionTitle('Exportação'),
                SizedBox(height: context.s(10)),
                TourTargetAnchor(
                  targetId: AppTourTargetId.settingsExportSection,
                  child: _SettingsBlock(
                    children: [
                      _OptionRow(
                        icon: Icons.file_download_outlined,
                        title: 'Formato preferido',
                        trailing: _SelectionPill(
                          _exportPreferenceLabel(settings.exportPreference),
                        ),
                        onTap: () => _showExportPreferenceSheet(
                          context,
                          controller,
                          settings,
                        ),
                      ),
                      _ToggleRow(
                        icon: Icons.preview_outlined,
                        title: 'Pré-visualizar antes de guardar',
                        value: settings.previewBeforeSaving,
                        onChanged: controller.setPreviewBeforeSaving,
                      ),
                      _OptionRow(
                        icon: Icons.tune_rounded,
                        title: 'Dígitos Sifarma',
                        subtitle: context
                            .trFormat(r'Código $code · Quantidade $quantity', {
                              'code': sifarma.codeDigits,
                              'quantity': sifarma.quantityDigits,
                            }),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _showSifarmaSheet(context, controller),
                      ),
                      _OptionRow(
                        icon: Icons.text_fields_rounded,
                        title: 'Modelo TXT',
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const CustomTemplateEditorPage(),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                SizedBox(height: context.s(24)),
                const _SectionTitle('Perfis de ficheiro'),
                SizedBox(height: context.s(10)),
                TourTargetAnchor(
                  targetId: AppTourTargetId.settingsProfilesSection,
                  child: _SettingsBlock(
                    children: [
                      for (final profile in settings.fileProfiles)
                        _OptionRow(
                          icon: profile.id == settings.selectedFileProfileId
                              ? Icons.check_circle_outline_rounded
                              : Icons.description_outlined,
                          title: profile.name,
                          subtitle: profile.layoutLabel,
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: () =>
                              _editFileProfile(controller, settings, profile),
                        ),
                      _OptionRow(
                        icon: Icons.add_rounded,
                        title: 'Novo perfil',
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () =>
                            _editFileProfile(controller, settings, null),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: context.s(24)),
                const _SectionTitle('Validades'),
                SizedBox(height: context.s(10)),
                TourTargetAnchor(
                  targetId: AppTourTargetId.settingsExpirySection,
                  child: _SettingsBlock(
                    children: [
                      _OptionRow(
                        icon: Icons.today_outlined,
                        title: 'Validade próxima',
                        subtitle: 'Marca o que expira dentro deste prazo',
                        trailing: _SelectionPill(
                          context.trFormat(r'$days dias', {
                            'days': settings.expiryAlertDays,
                          }),
                        ),
                        onTap: () =>
                            _showExpiryDaysSheet(context, controller, settings),
                      ),
                      if (widget.inventoryRepository != null)
                        _OptionRow(
                          icon: Icons.calendar_month_outlined,
                          title: 'Lembretes no calendário',
                          subtitle: 'Exporta um ficheiro .ics',
                          trailing: _exportingCalendar
                              ? const _BusyIndicator()
                              : const Icon(Icons.chevron_right),
                          onTap: () =>
                              _showCalendarSheet(context, controller, settings),
                        ),
                    ],
                  ),
                ),
                SizedBox(height: context.s(24)),
                const _SectionTitle('Dados e cópias'),
                SizedBox(height: context.s(10)),
                TourTargetAnchor(
                  targetId: AppTourTargetId.settingsDataSection,
                  child: _SettingsBlock(
                    children: [
                      _OptionRow(
                        icon: Icons.upload_file_outlined,
                        title: (_catalogState?.csvEntryCount ?? 0) == 0
                            ? 'Importar catálogo CSV'
                            : 'Reimportar catálogo CSV',
                        trailing: _importingCatalog
                            ? const _BusyIndicator()
                            : const Icon(Icons.chevron_right),
                        onTap: _importCatalog,
                      ),
                      _CatalogStateRow(
                        loading: _loadingCatalogState,
                        state: _catalogState,
                      ),
                      _OptionRow(
                        icon: Icons.ios_share_outlined,
                        title: 'Exportar backup',
                        subtitle: 'Inventários, catálogo e definições',
                        trailing: _exportingBackup
                            ? const _BusyIndicator()
                            : const Icon(Icons.chevron_right),
                        onTap: _exportBackup,
                      ),
                      _OptionRow(
                        icon: Icons.download_for_offline_outlined,
                        title: 'Importar backup',
                        subtitle: 'Substitui os dados deste dispositivo',
                        trailing: _importingBackup
                            ? const _BusyIndicator()
                            : const Icon(Icons.chevron_right),
                        onTap: _importBackup,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: context.s(24)),
                const _SectionTitle('Ajuda'),
                SizedBox(height: context.s(10)),
                _SettingsBlock(
                  children: [
                    TourTargetAnchor(
                      targetId: AppTourTargetId.settingsTourReplayButton,
                      child: _OptionRow(
                        icon: Icons.school_outlined,
                        title: 'Ver tutorial novamente',
                        trailing: const Icon(Icons.play_arrow_rounded),
                        onTap: () {
                          tourController?.startManualTour();
                        },
                      ),
                    ),
                    _ToggleRow(
                      icon: Icons.auto_awesome_outlined,
                      title: 'Mostrar tutorial automaticamente',
                      value: settings.tourAutoStartEnabled,
                      onChanged: controller.setTourAutoStartEnabled,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _qaController?.unregisterAction(AppQaActionId.settingsRefreshCatalogState);
    _pwaStatusTimer?.cancel();
    super.dispose();
  }

  Future<void> _showSifarmaSheet(
    BuildContext context,
    AppSettingsController controller,
  ) {
    return showAppBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) => ValueListenableBuilder<AppSettingsState>(
        valueListenable: controller,
        builder: (context, settings, _) {
          final profile = settings.sifarmaProfile;
          final example = InventoryExporter.formatFixedWidth([
            (code: '3761988', quantity: 2),
          ], profile).trimRight();
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                context.s(18),
                context.s(20),
                context.s(18),
                context.s(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Dígitos Sifarma',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  SizedBox(height: context.s(16)),
                  DigitsStepper(
                    label: 'Código',
                    value: profile.codeDigits,
                    max: FileProfile.maxCodeDigits,
                    onChanged: (v) => controller.setSifarmaProfile(
                      profile.copyWith(codeDigits: v),
                    ),
                  ),
                  SizedBox(height: context.s(8)),
                  DigitsStepper(
                    label: 'Quantidade',
                    value: profile.quantityDigits,
                    max: FileProfile.maxQuantityDigits,
                    onChanged: (v) => controller.setSifarmaProfile(
                      profile.copyWith(quantityDigits: v),
                    ),
                  ),
                  SizedBox(height: context.s(14)),
                  Text(
                    'Exemplo: 2 embalagens',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  SizedBox(height: context.s(4)),
                  SelectableText(
                    example,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontFamily: 'monospace',
                      color: context.palette.success,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _editFileProfile(
    AppSettingsController controller,
    AppSettingsState settings,
    FileProfile? existing,
  ) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await showAppBottomSheet<FileProfileEditResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      enableDrag: true,
      builder: (_) => FileProfileEditor(
        profile:
            existing ??
            FileProfile(
              id: 'perfil-${DateTime.now().millisecondsSinceEpoch}',
              name: 'Novo perfil',
            ),
        canDelete: existing != null,
      ),
    );
    if (result == null || !mounted) return;
    if (result.deleted) {
      await controller.deleteFileProfile(result.profile.id);
    } else {
      await controller.saveFileProfile(result.profile);
    }
  }

  Future<void> _showBarcodeRepeatIntervalSheet(
    BuildContext context,
    AppSettingsController controller,
    AppSettingsState settings,
  ) async {
    final selected = await showAppBottomSheet<int>(
      context: context,
      builder: (context) => _OptionsSheet<int>(
        title: 'Intervalo entre leituras iguais',
        value: settings.barcodeRepeatIntervalSeconds,
        options: [1, 2, 3, 5, 10, 15, 30]
            .map(
              (seconds) => _SheetOption(
                value: seconds,
                label: context.trFormat(r'$seconds segundos', {
                  'seconds': seconds,
                }),
              ),
            )
            .toList(),
      ),
    );
    if (selected != null) {
      await controller.setBarcodeRepeatIntervalSeconds(selected);
    }
  }

  Future<void> _showExportPreferenceSheet(
    BuildContext context,
    AppSettingsController controller,
    AppSettingsState settings,
  ) async {
    final selected = await showAppBottomSheet<ExportPreference>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) {
        return _OptionsSheet<ExportPreference>(
          title: 'Formato preferido',
          value: settings.exportPreference,
          options: const [
            _SheetOption(value: ExportPreference.csv, label: 'CSV'),
            _SheetOption(value: ExportPreference.json, label: 'JSON'),
            _SheetOption(value: ExportPreference.txt, label: 'TXT'),
            _SheetOption(value: ExportPreference.sifarma, label: 'Sifarma'),
          ],
        );
      },
    );
    if (selected != null) {
      await controller.setExportPreference(selected);
    }
  }

  Future<void> _showExpiryDaysSheet(
    BuildContext context,
    AppSettingsController controller,
    AppSettingsState settings,
  ) async {
    final selected = await showAppBottomSheet<int>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) {
        return _OptionsSheet<int>(
          title: 'Validade próxima',
          value: settings.expiryAlertDays,
          options: const [
            _SheetOption(value: 7, label: '7 dias'),
            _SheetOption(value: 15, label: '15 dias'),
            _SheetOption(value: 30, label: '30 dias'),
            _SheetOption(value: 60, label: '60 dias'),
          ],
        );
      },
    );
    if (selected != null) {
      await controller.setExpiryAlertDays(selected);
    }
  }

  Future<void> _showCalendarSheet(
    BuildContext context,
    AppSettingsController controller,
    AppSettingsState settings,
  ) async {
    final days = await showAppBottomSheet<int>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) => _OptionsSheet<int>(
        title: 'Lembrete antes da validade',
        value: settings.calendarReminderDaysBefore,
        options: const [
          _SheetOption(value: 0, label: 'No dia'),
          _SheetOption(value: 1, label: '1 dia antes'),
          _SheetOption(value: 3, label: '3 dias antes'),
          _SheetOption(value: 7, label: '7 dias antes'),
          _SheetOption(value: 14, label: '14 dias antes'),
          _SheetOption(value: 30, label: '30 dias antes'),
          _SheetOption(value: 60, label: '60 dias antes'),
          _SheetOption(value: 90, label: '90 dias antes'),
        ],
      ),
    );
    if (days == null || !context.mounted) return;
    await controller.setCalendarReminderDaysBefore(days);
    if (!context.mounted) return;
    final repeat = await showAppBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      builder: (context) => _OptionsSheet<String>(
        title: 'Repetir até à validade',
        value: settings.calendarReminderRepeat,
        options: const [
          _SheetOption(value: 'never', label: 'Nunca'),
          _SheetOption(value: 'every1Day', label: 'Todos os dias'),
          _SheetOption(value: 'every3Days', label: 'De 3 em 3 dias'),
          _SheetOption(value: 'every7Days', label: 'De 7 em 7 dias'),
        ],
      ),
    );
    if (repeat == null) return;
    await controller.setCalendarReminderRepeat(repeat);
    if (!mounted) return;
    await _exportCalendar(controller.value);
  }

  String _exportPreferenceLabel(ExportPreference preference) {
    switch (preference) {
      case ExportPreference.csv:
        return 'CSV';
      case ExportPreference.json:
        return 'JSON';
      case ExportPreference.txt:
        return 'TXT';
      case ExportPreference.sifarma:
        return 'Sifarma';
    }
  }
}

class CustomTemplateEditorPage extends StatefulWidget {
  const CustomTemplateEditorPage({super.key});

  @override
  State<CustomTemplateEditorPage> createState() =>
      _CustomTemplateEditorPageState();
}

class _CustomTemplateEditorPageState extends State<CustomTemplateEditorPage> {
  late final TextEditingController _controller;

  static const _variables = [
    ('codigo', 'Código'),
    ('nome', 'Nome'),
    ('quantidade', 'Qtd'),
    ('lote', 'Lote'),
    ('validade', 'Validade'),
    ('sessao', 'Inventário'),
    ('data', 'Data'),
    ('substancia', 'Substância'),
    ('dosagem', 'Dosagem'),
    ('forma', 'Forma'),
    ('apresentacao', 'Apresentação'),
    ('titular', 'Titular'),
    ('bula_url', 'FI URL'),
    ('rcm_url', 'RCM URL'),
    ('fonte', 'Fonte'),
  ];

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = SettingsScope.of(context).value;
    if (_controller.text.isEmpty) {
      _controller.text = settings.customTxtTemplate;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = SettingsScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.s(18),
            context.s(14),
            context.s(18),
            context.s(28),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PageHeader(
                title: 'Modelo TXT',
                subtitle: 'Texto de cada leitura no ficheiro TXT',
                trailing: IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back),
                ),
              ),
              SizedBox(height: context.s(28)),
              const _SectionTitle('Modelo'),
              SizedBox(height: context.s(12)),
              Expanded(
                child: TextField(
                  controller: _controller,
                  maxLines: null,
                  expands: true,
                  style: Theme.of(context).textTheme.titleMedium,
                  decoration: const InputDecoration(
                    hintText:
                        '{{codigo}} - {{nome}} [{{quantidade}}]\n{{dosagem}} {{forma}}\n{{bula_url}}',
                  ),
                ),
              ),
              SizedBox(height: context.s(20)),
              const _SectionTitle('Inserir campo'),
              SizedBox(height: context.s(12)),
              Wrap(
                spacing: context.s(10),
                runSpacing: context.s(10),
                children: _variables
                    .map(
                      (entry) => _VariableChip(
                        label: entry.$2,
                        onTap: () => _insertVariable(entry.$1),
                      ),
                    )
                    .toList(),
              ),
              SizedBox(height: context.s(28)),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        _controller.text =
                            AppSettingsState.defaultCustomTxtTemplate;
                      },
                      child: const Text('Repor'),
                    ),
                  ),
                  SizedBox(width: context.s(14)),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        await controller.setCustomTxtTemplate(_controller.text);
                        if (context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                      child: const Text('Guardar'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _insertVariable(String variable) {
    final token = '{{$variable}}';
    final selection = _controller.selection;
    final start = selection.start < 0
        ? _controller.text.length
        : selection.start;
    final end = selection.end < 0 ? _controller.text.length : selection.end;
    final next = _controller.text.replaceRange(start, end, token);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }
}

class _CatalogStateRow extends StatelessWidget {
  const _CatalogStateRow({required this.loading, required this.state});

  final bool loading;
  final CatalogState? state;

  @override
  Widget build(BuildContext context) {
    final importedAt = state?.csvLastImportedAt;
    final subtitle = loading
        ? 'A carregar...'
        : importedAt == null
        ? 'Nenhum CSV importado'
        : context.trFormat(r'$entries entradas · $date', {
            'entries': state?.csvEntryCount ?? 0,
            'date': _formatDateTime(importedAt),
          });
    return _OptionRow(
      icon: Icons.inventory_2_outlined,
      title: 'Catálogo',
      subtitle: subtitle,
      trailing: const SizedBox.shrink(),
    );
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.action,
  });

  final String title;
  final String subtitle;
  final Widget trailing;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: context.s(42), child: trailing),
        SizedBox(width: context.s(12)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              SizedBox(height: context.s(3)),
              Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: context.s(4)),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.labelMedium?.copyWith(fontSize: 13, letterSpacing: 0.2),
      ),
    );
  }
}

class _BusyIndicator extends StatelessWidget {
  const _BusyIndicator();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: context.s(24),
      height: context.s(24),
      child: const CircularProgressIndicator(strokeWidth: 2),
    );
  }
}

class _SettingsBlock extends StatelessWidget {
  const _SettingsBlock({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.s(16),
          vertical: context.s(10),
        ),
        child: Column(children: children),
      ),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.icon,
    required this.title,
    required this.trailing,
    this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(context.s(18)),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.s(8),
          vertical: context.s(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _LeadingIcon(icon: icon),
            SizedBox(width: context.s(14)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (subtitle case final subtitle?) ...[
                    SizedBox(height: context.s(3)),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: context.s(12)),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: context.s(144)),
              child: trailing,
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(context.s(18)),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.s(8),
          vertical: context.s(8),
        ),
        child: Row(
          children: [
            _LeadingIcon(icon: icon),
            SizedBox(width: context.s(14)),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            SizedBox(width: context.s(12)),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _LeadingIcon extends StatelessWidget {
  const _LeadingIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: context.s(42),
      height: context.s(42),
      decoration: BoxDecoration(
        color: context.palette.surfaceMuted,
        borderRadius: BorderRadius.circular(context.s(12)),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        color: context.palette.textSecondary,
        size: context.s(20),
      ),
    );
  }
}

class _SelectionPill extends StatelessWidget {
  const _SelectionPill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.s(14),
        vertical: context.s(10),
      ),
      decoration: BoxDecoration(
        color: context.palette.surfaceMuted,
        borderRadius: BorderRadius.circular(context.s(14)),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 13),
      ),
    );
  }
}

class _VariableChip extends StatelessWidget {
  const _VariableChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(context.s(12)),
      child: Ink(
        padding: EdgeInsets.symmetric(
          horizontal: context.s(12),
          vertical: context.s(10),
        ),
        decoration: BoxDecoration(
          color: context.palette.surface,
          borderRadius: BorderRadius.circular(context.s(12)),
        ),
        child: Text(label, style: Theme.of(context).textTheme.titleSmall),
      ),
    );
  }
}

class _SheetOption<T> {
  const _SheetOption({required this.value, required this.label});

  final T value;
  final String label;
}

class _OptionsSheet<T> extends StatelessWidget {
  const _OptionsSheet({
    required this.title,
    required this.value,
    required this.options,
  });

  final String title;
  final T value;
  final List<_SheetOption<T>> options;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.s(18),
          context.s(20),
          context.s(18),
          context.s(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            SizedBox(height: context.s(16)),
            ...options.map((option) {
              final selected = option.value == value;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(option.label),
                trailing: selected ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(context).pop(option.value),
              );
            }),
          ],
        ),
      ),
    );
  }
}
