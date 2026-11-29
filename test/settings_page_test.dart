import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/app/settings/app_settings.dart';
import 'package:open_pharma_stock/app/settings/settings_page.dart';
import 'package:open_pharma_stock/app/settings/settings_scope.dart';
import 'package:open_pharma_stock/app/theme/app_theme.dart';
import 'package:open_pharma_stock/app/tour/app_tour_controller.dart';
import 'package:open_pharma_stock/app/tour/app_tour_overlay.dart';
import 'package:open_pharma_stock/app/tour/app_tour_scope.dart';
import 'package:open_pharma_stock/app/tour/app_tour_state.dart';
import 'package:open_pharma_stock/export/inventory_exporter.dart';
import 'package:open_pharma_stock/features/inventory/presentation/file_profile_editor.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_medication_catalog.dart';
import 'support/test_backup_service.dart';

void main() {
  Future<({AppSettingsController settings, AppTourController tour})>
  createHarness({Map<String, Object> preferences = const {}}) async {
    SharedPreferences.setMockInitialValues(preferences);
    final sharedPreferences = await SharedPreferences.getInstance();
    final repository = InMemoryInventoryRepository();
    final settings = AppSettingsController(preferences: sharedPreferences);
    final catalogRepository = TestMedicationCatalogRepository();
    final enrichmentService = createTestEnrichmentService(
      repository: catalogRepository,
    );
    final tour = AppTourController(
      settingsController: settings,
      repository: repository,
      exporter: InventoryExporter(
        repository: repository,
        enrichmentService: enrichmentService,
      ),
      backupService: createTestBackupService(settingsController: settings),
      catalogImporter: createTestCatalogImporter(repository: catalogRepository),
      catalogRepository: catalogRepository,
      enrichmentService: enrichmentService,
    );
    return (settings: settings, tour: tour);
  }

  Future<({AppSettingsController settings, AppTourController tour})>
  pumpSettingsPage(
    WidgetTester tester, {
    Map<String, Object> preferences = const {},
    InMemoryInventoryRepository? inventoryRepository,
  }) async {
    final harness = await createHarness(preferences: preferences);
    final catalogRepository = TestMedicationCatalogRepository();

    await tester.pumpWidget(
      SettingsScope(
        controller: harness.settings,
        child: AppTourScope(
          controller: harness.tour,
          child: MaterialApp(
            navigatorKey: harness.tour.navigatorKey,
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) {
              return AppTourOverlay(child: child ?? const SizedBox.shrink());
            },
            home: SettingsPage(
              inventoryRepository: inventoryRepository,
              backupService: createTestBackupService(
                settingsController: harness.settings,
              ),
              catalogImporter: createTestCatalogImporter(
                repository: catalogRepository,
              ),
              catalogRepository: catalogRepository,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return harness;
  }

  testWidgets('settings help tour reaches every step on a phone screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final harness = await pumpSettingsPage(
      tester,
      preferences: {'scanner.save_read_photos': true},
      inventoryRepository: InMemoryInventoryRepository(),
    );
    final tour = harness.tour;

    Future<void> settle(Future<void> action) async {
      var done = false;
      action.whenComplete(() => done = true);
      for (var i = 0; i < 100 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done, isTrue, reason: 'o tutorial não terminou o passo');
    }

    await settle(tour.startPageTour(AppTourTopic.settings));
    final total = tour.value.steps.length;
    final seen = <String>[tour.value.steps[tour.value.stepIndex].id];
    while (tour.value.isActive && tour.value.stepIndex < total - 1) {
      expect(tour.value.isBusy, isFalse, reason: 'preso em ${seen.last}');
      await settle(tour.next());
      expect(
        tour.value.isBusy,
        isFalse,
        reason: 'preso depois de ${seen.last}',
      );
      seen.add(tour.value.steps[tour.value.stepIndex].id);
    }
    expect(seen, hasLength(total));
  });

  testWidgets('settings drop rows that only show fixed values', (tester) async {
    await pumpSettingsPage(
      tester,
      preferences: {'app.theme_mode': ThemeMode.light.name},
    );

    expect(find.text('Tema'), findsNothing);
    expect(find.text('Escuro'), findsNothing);
    expect(find.text('Modo de leitura'), findsNothing);
    expect(find.text('Confirmar embalagens repetidas'), findsNothing);
    expect(find.text('Pesquisa online no INFARMED'), findsNothing);
  });

  testWidgets('settings set the barcode quantity prompt mode', (tester) async {
    final harness = await pumpSettingsPage(tester);

    expect(find.text('Nos códigos de barras'), findsOneWidget);
    expect(find.text('Sempre'), findsOneWidget);

    await tester.tap(find.text('Nos códigos de barras'));
    await tester.pumpAndSettle();
    expect(find.text('Nunca'), findsOneWidget);
    await tester.tap(find.text('Só ao repetir'));
    await tester.pumpAndSettle();

    expect(
      harness.settings.value.barcodeQuantityPrompt,
      BarcodeQuantityPrompt.fromSecond,
    );
    expect(find.text('Só ao repetir'), findsOneWidget);
  });

  testWidgets('settings edit Sifarma digits', (tester) async {
    final harness = await pumpSettingsPage(tester);
    final before = harness.settings.value.sifarmaProfile.codeDigits;

    final rowFinder = find.text('Dígitos Sifarma');
    await tester.dragUntilVisible(
      rowFinder,
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(rowFinder);
    await tester.pumpAndSettle();

    expect(find.byType(DigitsStepper), findsNWidgets(2));
    await tester.tap(find.byTooltip('Mais').first);
    await tester.pumpAndSettle();

    expect(harness.settings.value.sifarmaProfile.codeDigits, before + 1);
  });

  testWidgets('settings list file profiles and open the editor', (
    tester,
  ) async {
    final harness = await pumpSettingsPage(tester);

    final newFinder = find.text('Novo perfil');
    await tester.dragUntilVisible(
      newFinder,
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    for (final profile in harness.settings.value.fileProfiles) {
      expect(find.text(profile.name), findsWidgets);
    }

    await tester.tap(newFinder);
    await tester.pumpAndSettle();

    expect(find.byType(FileProfileEditor), findsOneWidget);
  });

  testWidgets('settings do not expose unsupported duplicate action', (
    tester,
  ) async {
    await pumpSettingsPage(
      tester,
      preferences: {
        'scanner.duplicate_action': DuplicateCodeAction.countPlusOne.name,
      },
    );

    expect(find.text('Comportamento de repetição'), findsNothing);
    expect(find.text('Auto-incrementar'), findsNothing);
    expect(find.text('Ignorar'), findsNothing);
  });

  testWidgets('settings describe expiry markers without notification promise', (
    tester,
  ) async {
    await pumpSettingsPage(tester);

    final expiryFinder = find.text('Validade próxima');
    await tester.dragUntilVisible(
      expiryFinder,
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    expect(expiryFinder, findsOneWidget);
    expect(find.text('Alertas de validade'), findsNothing);
    expect(find.text('Marcar/filtrar validades próximas'), findsNothing);
  });

  testWidgets(
    'settings can replay the tutorial manually without changing auto-start',
    (tester) async {
      final harness = await createHarness(
        preferences: {'tour.auto_start_enabled': false},
      );
      final catalogRepository = TestMedicationCatalogRepository();

      await tester.pumpWidget(
        SettingsScope(
          controller: harness.settings,
          child: AppTourScope(
            controller: harness.tour,
            child: MaterialApp(
              navigatorKey: harness.tour.navigatorKey,
              theme: buildAppTheme(Brightness.dark),
              builder: (context, child) {
                return AppTourOverlay(child: child ?? const SizedBox.shrink());
              },
              home: SettingsPage(
                backupService: createTestBackupService(
                  settingsController: harness.settings,
                ),
                catalogImporter: createTestCatalogImporter(
                  repository: catalogRepository,
                ),
                catalogRepository: catalogRepository,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final replayFinder = find.text('Ver tutorial novamente');
      await tester.dragUntilVisible(
        replayFinder,
        find.byType(ListView),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      await tester.tap(replayFinder);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(harness.tour.value.isActive, isTrue);
      expect(
        find.text('Passo 1 de ${harness.tour.value.steps.length}'),
        findsOneWidget,
      );
      expect(harness.tour.value.currentStep?.id, 'sessions.new_session');

      await harness.tour.skip();
      await tester.pump();
      // Deixa terminar as esperas com tempo limite do tutorial.
      await tester.pump(const Duration(seconds: 5));

      expect(harness.tour.value.isActive, isFalse);
      expect(harness.settings.value.tourAutoStartEnabled, isFalse);
      expect(
        harness.settings.value.lastDismissedTourVersion,
        AppSettingsState.currentTourVersion,
      );
    },
  );
}
