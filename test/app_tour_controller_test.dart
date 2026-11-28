import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/app/settings/app_settings.dart';
import 'package:open_pharma_stock/app/theme/app_theme.dart';
import 'package:open_pharma_stock/app/tour/app_tour_controller.dart';
import 'package:open_pharma_stock/app/tour/app_tour_overlay.dart';
import 'package:open_pharma_stock/app/tour/app_tour_scope.dart';
import 'package:open_pharma_stock/app/tour/app_tour_state.dart';
import 'package:open_pharma_stock/app/tour/app_tour_targets.dart';
import 'package:open_pharma_stock/export/inventory_exporter.dart';
import 'package:open_pharma_stock/features/inventory/data/in_memory_inventory_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_medication_catalog.dart';
import 'support/test_backup_service.dart';

void main() {
  Future<AppTourController> createController({
    Map<String, Object> preferences = const {},
    InMemoryInventoryRepository? repository,
  }) async {
    SharedPreferences.setMockInitialValues(preferences);
    final prefs = await SharedPreferences.getInstance();
    final repo = repository ?? InMemoryInventoryRepository();
    final settings = AppSettingsController(preferences: prefs);
    final catalogRepository = TestMedicationCatalogRepository();
    final enrichmentService = createTestEnrichmentService(
      repository: catalogRepository,
    );
    return AppTourController(
      settingsController: settings,
      repository: repo,
      exporter: InventoryExporter(
        repository: repo,
        enrichmentService: enrichmentService,
      ),
      backupService: createTestBackupService(settingsController: settings),
      catalogImporter: createTestCatalogImporter(repository: catalogRepository),
      catalogRepository: catalogRepository,
      enrichmentService: enrichmentService,
    );
  }

  test('general tour without inventories stays on the start screen', () async {
    final controller = await createController();

    final steps = await controller.buildStepsForTesting(
      AppTourStartOrigin.manualReplay,
    );

    expect(steps.map((step) => step.id), [
      'sessions.new_session',
      'general.open_reader',
      'general.point',
      'general.mistake',
      'general.export',
      'general.help',
    ]);
    expect(steps.every((step) => step.page == AppTourPage.sessions), isTrue);
    expect(steps.every((step) => step.enterActionId == null), isTrue);
    expect(steps.last.nextLabel, 'Terminar');
  });

  test('automatic first-run is short and never opens the camera', () async {
    final repository = InMemoryInventoryRepository();
    await repository.createSession('Prateleira A');
    final controller = await createController(repository: repository);

    final steps = await controller.buildStepsForTesting(
      AppTourStartOrigin.automatic,
    );

    expect(steps.length, inInclusiveRange(4, 6));
    expect(steps.first.id, 'sessions.new_session');
    expect(steps.every((step) => step.page == AppTourPage.sessions), isTrue);
    expect(
      steps.any((step) => step.enterActionId == AppTourActionId.openScanner),
      isFalse,
    );
    expect(steps.last.nextLabel, 'Começar');
  });

  test(
    'general tour replay with an inventory shows the real screens',
    () async {
      final repository = InMemoryInventoryRepository();
      await repository.createSession('Prateleira A');
      final controller = await createController(repository: repository);

      final steps = await controller.buildStepsForTesting(
        AppTourStartOrigin.manualReplay,
      );
      final byId = {for (final step in steps) step.id: step};

      expect(steps, hasLength(6));
      expect(byId['general.open_reader']!.page, AppTourPage.inventory);
      expect(
        byId['general.point']!.targetId,
        AppTourTargetId.inventoryScannerCamera,
      );
      // Os passos do leitor abrem o leitor antes de apontar para ele.
      expect(byId['general.point']!.enterActionId, AppTourActionId.openScanner);
      expect(
        byId['general.mistake']!.enterActionId,
        AppTourActionId.openScanner,
      );
      expect(byId['general.export']!.page, AppTourPage.export);
      expect(byId['general.export']!.enterActionId, AppTourActionId.openExport);
      expect(steps.last.page, AppTourPage.sessions);
    },
  );

  test('every page has a short tour that stays on that page', () async {
    final controller = await createController();
    const pages = {
      AppTourTopic.sessions: AppTourPage.sessions,
      AppTourTopic.inventory: AppTourPage.inventory,
      AppTourTopic.reader: AppTourPage.inventory,
      AppTourTopic.export: AppTourPage.export,
      AppTourTopic.settings: AppTourPage.settings,
      AppTourTopic.productDetail: AppTourPage.productDetail,
    };
    for (final entry in pages.entries) {
      final steps = controller.pageStepsFor(entry.key);
      expect(steps.length, inInclusiveRange(3, 8), reason: '${entry.key}');
      expect(
        steps.every((step) => step.page == entry.value),
        isTrue,
        reason: '${entry.key}',
      );
    }
    final readerSteps = controller.pageStepsFor(AppTourTopic.reader);
    expect(
      readerSteps.every(
        (step) => step.enterActionId == AppTourActionId.openScanner,
      ),
      isTrue,
    );
  });

  test('every tour target is used by some step', () async {
    final repository = InMemoryInventoryRepository();
    await repository.createSession('Prateleira A');
    final controller = await createController(repository: repository);
    final used = <AppTourTargetId>{
      for (final step in await controller.buildStepsForTesting(
        AppTourStartOrigin.manualReplay,
      ))
        ?step.targetId,
      for (final topic in AppTourTopic.values)
        for (final step in controller.pageStepsFor(topic)) ?step.targetId,
    };
    expect(used, AppTourTargetId.values.toSet());
  });

  testWidgets(
    'page tour drops hidden optional steps and keeps general tour state',
    (tester) async {
      final controller = await createController();
      Widget anchor(AppTourTargetId id, {double height = 40}) =>
          TourTargetAnchor(
            targetId: id,
            child: SizedBox(width: 100, height: height),
          );
      await tester.pumpWidget(
        AppTourScope(
          controller: controller,
          child: MaterialApp(
            navigatorKey: controller.navigatorKey,
            home: Scaffold(
              body: Column(
                children: [
                  anchor(AppTourTargetId.exportFormatSection),
                  anchor(AppTourTargetId.exportModeSection, height: 0),
                  anchor(AppTourTargetId.exportPreviewSection),
                  anchor(AppTourTargetId.exportSaveButton),
                ],
              ),
            ),
          ),
        ),
      );

      final start = controller.startPageTour(AppTourTopic.export);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await start;

      expect(controller.value.isActive, isTrue);
      expect(controller.value.origin, AppTourStartOrigin.pageHelp);
      expect(controller.value.steps.map((step) => step.id), [
        'export.destination',
        'export.preview',
        'export.save',
      ]);
      expect(controller.value.steps.last.nextLabel, 'Terminar');

      await controller.skip();
      expect(controller.value.isActive, isFalse);
      expect(
        controller.settingsController.value.lastDismissedTourVersion,
        isNull,
      );
    },
  );

  testWidgets('waitForTarget is safe when the target is not mounted', (
    tester,
  ) async {
    final controller = await createController();

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));

    final future = controller.waitForTarget(
      AppTourTargetId.inventorySearchButton,
      maxAttempts: 1,
    );
    await tester.pump();
    await tester.pump();

    expect(await future, isFalse);
  });

  testWidgets('target rectangle is clipped to the visible viewport', (
    tester,
  ) async {
    final targets = AppTourTargets();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 100,
              height: 40,
              child: ClipRect(
                child: Transform.translate(
                  offset: const Offset(0, -30),
                  child: SizedBox(
                    key: targets.keyOf(AppTourTargetId.inventoryProductsList),
                    width: 100,
                    height: 100,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final rect = targets.rectOf(AppTourTargetId.inventoryProductsList);
    expect(rect, isNotNull);
    expect(rect!.height, 10);
  });

  testWidgets('skip and complete update persisted tutorial state', (
    tester,
  ) async {
    final controller = await createController();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: controller.navigatorKey,
        home: Builder(
          builder: (context) {
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );

    controller.value = AppTourState(
      isActive: true,
      steps: const [
        AppTourStep(
          id: 'test',
          page: AppTourPage.sessions,
          title: 'Teste',
          description: 'Teste',
        ),
      ],
    );

    await controller.skip();
    expect(controller.value.isActive, isFalse);
    expect(
      controller.settingsController.value.lastDismissedTourVersion,
      AppSettingsState.currentTourVersion,
    );

    controller.value = AppTourState(
      isActive: true,
      steps: const [
        AppTourStep(
          id: 'test',
          page: AppTourPage.sessions,
          title: 'Teste',
          description: 'Teste',
        ),
      ],
    );

    await controller.complete();
    expect(controller.value.isActive, isFalse);
    expect(
      controller.settingsController.value.lastCompletedTourVersion,
      AppSettingsState.currentTourVersion,
    );
  });

  testWidgets(
    'tour controls stay reachable with large text, keyboard, and reduced motion',
    (tester) async {
      final controller = await createController();
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var underlyingActionWasTapped = false;
      controller.value = const AppTourState(
        isActive: true,
        stepIndex: 1,
        steps: [
          AppTourStep(
            id: 'first',
            page: AppTourPage.sessions,
            title: 'Primeiro passo',
            description: 'Descrição.',
          ),
          AppTourStep(
            id: 'second',
            page: AppTourPage.sessions,
            title: 'Segundo passo',
            description:
                'Esta descrição confirma que o cartão pode adaptar-se a texto ampliado sem esconder os controlos de navegação.',
          ),
        ],
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 640),
            textScaler: TextScaler.linear(1.8),
            viewInsets: EdgeInsets.only(bottom: 250),
            disableAnimations: true,
          ),
          child: AppTourScope(
            controller: controller,
            child: MaterialApp(
              theme: buildAppTheme(Brightness.dark),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.8),
                  viewInsets: const EdgeInsets.only(bottom: 250),
                ),
                child: AppTourOverlay(child: child ?? const SizedBox.shrink()),
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: TextButton(
                    onPressed: () => underlyingActionWasTapped = true,
                    child: const Text('Ação de fundo'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ignorar'), findsOneWidget);
      expect(find.text('Anterior'), findsOneWidget);
      expect(find.text('Seguinte'), findsOneWidget);
      expect(
        tester.getBottomRight(find.text('Seguinte')).dy,
        lessThanOrEqualTo(390),
      );
      await tester.tapAt(const Offset(20, 20));
      expect(underlyingActionWasTapped, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
