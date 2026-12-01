import 'dart:async';

import 'package:flutter/material.dart';

import '../backup/app_backup_service.dart';
import '../../export/inventory_exporter.dart';
import '../../features/inventory/domain/inventory_repository.dart';
import '../../features/inventory/presentation/inventory_page.dart';
import '../../features/inventory/presentation/product_detail_page.dart';
import '../../features/medication_catalog/data/catalog_csv_importer.dart';
import '../../features/medication_catalog/domain/medication_catalog_repository.dart';
import '../../features/medication_catalog/domain/medication_enrichment_service.dart';
import '../settings/app_settings.dart';
import '../settings/settings_page.dart';
import 'app_tour_state.dart';
import 'app_tour_targets.dart';

class AppTourController extends ValueNotifier<AppTourState> {
  AppTourController({
    required this.settingsController,
    required this.repository,
    required this.exporter,
    required this.backupService,
    required this.catalogImporter,
    required this.catalogRepository,
    required this.enrichmentService,
  }) : super(const AppTourState());

  final AppSettingsController settingsController;
  final InventoryRepository repository;
  final InventoryExporter exporter;
  final AppBackupService backupService;
  final CatalogCsvImporter catalogImporter;
  final MedicationCatalogRepository catalogRepository;
  final MedicationEnrichmentService enrichmentService;
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final AppTourTargets targets = AppTourTargets();

  final Map<AppTourActionId, Future<void> Function()> _actions = {};
  bool _autoStartAttempted = false;
  AppTourPage? _visiblePage;

  void registerAction(
    AppTourActionId actionId,
    Future<void> Function() callback,
  ) {
    _actions[actionId] = callback;
  }

  void unregisterAction(AppTourActionId actionId) {
    _actions.remove(actionId);
  }

  Future<void> maybeStartAutomatically() async {
    if (_autoStartAttempted || value.isActive) {
      return;
    }
    _autoStartAttempted = true;
    if (!settingsController.value.shouldAutoStartTour) {
      return;
    }
    await _startTour(AppTourStartOrigin.automatic);
  }

  Future<void> startManualTour() async {
    await _startTour(AppTourStartOrigin.manualReplay);
  }

  /// Tutorial do ecrã atual (botão "?"). Não navega: mostra só o que está
  /// neste ecrã e não mexe no estado do tutorial geral.
  Future<void> startPageTour(AppTourTopic topic) async {
    if (topic == AppTourTopic.general) {
      await startManualTour();
      return;
    }
    if (value.isActive) {
      value = const AppTourState();
    }
    final steps = _finishLabel(
      pageStepsFor(topic).where(_isStepAvailableNow).toList(),
      'Terminar',
    );
    if (steps.isEmpty) {
      return;
    }
    value = AppTourState(
      isActive: true,
      isBusy: true,
      stepIndex: 0,
      steps: steps,
      origin: AppTourStartOrigin.pageHelp,
    );
    await _activateStep(0);
  }

  void markPageVisible(AppTourPage page) {
    _visiblePage = page;
  }

  Future<void> next() async {
    if (!value.isActive || value.isBusy) {
      return;
    }
    final nextIndex = value.stepIndex + 1;
    if (nextIndex >= value.steps.length) {
      await complete();
      return;
    }
    await _activateStep(nextIndex);
  }

  Future<void> previous() async {
    if (!value.isActive || value.isBusy || !value.hasPrevious) {
      return;
    }
    await _activateStep(value.stepIndex - 1);
  }

  Future<void> skip() async {
    if (!value.isActive) {
      return;
    }
    if (value.origin != AppTourStartOrigin.pageHelp) {
      await settingsController.markTourDismissed();
    }
    value = const AppTourState();
  }

  Future<void> complete() async {
    if (!value.isActive) {
      return;
    }
    if (value.origin != AppTourStartOrigin.pageHelp) {
      await settingsController.markTourCompleted();
    }
    value = const AppTourState();
  }

  Future<void> _startTour(AppTourStartOrigin origin) async {
    if (value.isActive) {
      value = const AppTourState();
    }

    final steps = await buildStepsForTesting(origin);
    if (steps.isEmpty) {
      return;
    }

    _visiblePage = null;

    value = AppTourState(
      isActive: true,
      isBusy: true,
      stepIndex: 0,
      steps: steps,
      origin: origin,
    );

    await _activateStep(0);
  }

  /// Tutorial geral: criar inventário, ler embalagens, corrigir enganos e
  /// exportar para o Sifarma. Na primeira visita (ou sem inventários) fica
  /// no ecrã inicial; ao rever com inventários, mostra os ecrãs reais.
  @visibleForTesting
  Future<List<AppTourStep>> buildStepsForTesting(
    AppTourStartOrigin origin,
  ) async {
    final sessions = await repository.listSessions();
    final live =
        origin == AppTourStartOrigin.manualReplay && sessions.isNotEmpty;
    final steps = <AppTourStep>[
      const AppTourStep(
        id: 'sessions.new_session',
        page: AppTourPage.sessions,
        title: 'Novo inventário',
        description:
            'Crie um inventário para cada sítio que vai contar, como Armazém ou Balcão.',
        targetId: AppTourTargetId.sessionsNewSessionFab,
        allowBack: false,
      ),
      AppTourStep(
        id: 'general.open_reader',
        page: live ? AppTourPage.inventory : AppTourPage.sessions,
        title: 'Abrir o leitor',
        description:
            'Dentro do inventário, toque em Abrir leitor para começar a contar.',
        targetId: live ? AppTourTargetId.inventoryScannerFab : null,
        enterActionId: live ? AppTourActionId.closeScanner : null,
      ),
      AppTourStep(
        id: 'general.point',
        page: live ? AppTourPage.inventory : AppTourPage.sessions,
        title: 'Apontar às caixas',
        description:
            'Aponte a câmara ao código de cada embalagem e a contagem sobe sozinha.',
        targetId: live ? AppTourTargetId.inventoryScannerCamera : null,
        enterActionId: live ? AppTourActionId.openScanner : null,
      ),
      AppTourStep(
        id: 'general.mistake',
        page: live ? AppTourPage.inventory : AppTourPage.sessions,
        title: 'Enganou-se?',
        description:
            'Toque em Anular na última leitura, ou em Foi engano quando a app perguntar.',
        targetId: live ? AppTourTargetId.inventoryScannerLastRead : null,
        enterActionId: live ? AppTourActionId.openScanner : null,
      ),
      AppTourStep(
        id: 'general.export',
        page: live ? AppTourPage.export : AppTourPage.sessions,
        title: 'Enviar ao Sifarma',
        description:
            'No fim, toque em Exportar e mande o ficheiro para o computador da farmácia.',
        targetId: live ? AppTourTargetId.exportSaveButton : null,
        enterActionId: live ? AppTourActionId.openExport : null,
      ),
      const AppTourStep(
        id: 'general.help',
        page: AppTourPage.sessions,
        title: 'Mais ajuda',
        description:
            'Toque em ? em qualquer ecrã para ver o que lá pode fazer.',
        targetId: AppTourTargetId.sessionsHelpButton,
      ),
    ];
    return _finishLabel(
      steps,
      origin == AppTourStartOrigin.automatic ? 'Começar' : 'Terminar',
    );
  }

  /// Passos do tutorial de cada ecrã (antes de retirar os opcionais que não
  /// estão visíveis).
  @visibleForTesting
  List<AppTourStep> pageStepsFor(AppTourTopic topic) {
    switch (topic) {
      case AppTourTopic.general:
        return const [];
      case AppTourTopic.sessions:
        return _sessionsSteps;
      case AppTourTopic.inventory:
        return _inventorySteps;
      case AppTourTopic.reader:
        return _readerSteps;
      case AppTourTopic.export:
        return _exportSteps;
      case AppTourTopic.settings:
        return _settingsSteps;
      case AppTourTopic.productDetail:
        return _productDetailSteps;
    }
  }

  static const _sessionsSteps = [
    AppTourStep(
      id: 'sessions.help.new',
      page: AppTourPage.sessions,
      title: 'Novo inventário',
      description:
          'Use um inventário por local ou por dia de contagem; os anteriores ficam guardados.',
      targetId: AppTourTargetId.sessionsNewSessionFab,
      allowBack: false,
    ),
    AppTourStep(
      id: 'sessions.help.list',
      page: AppTourPage.sessions,
      title: 'Os seus inventários',
      description: 'Toque num inventário para continuar a contar onde ficou.',
      targetId: AppTourTargetId.sessionsSessionList,
    ),
    AppTourStep(
      id: 'sessions.help.settings',
      page: AppTourPage.sessions,
      title: 'Definições',
      description:
          'Ajuste o leitor, a exportação e as validades, ou reveja o tutorial geral.',
      targetId: AppTourTargetId.sessionsSettingsButton,
    ),
  ];

  static const _inventorySteps = [
    AppTourStep(
      id: 'inventory.summary',
      page: AppTourPage.inventory,
      title: 'Resumo',
      description:
          'Mostra quantos produtos e embalagens já contou e qual foi a última leitura.',
      targetId: AppTourTargetId.inventorySummaryStrip,
      allowBack: false,
    ),
    AppTourStep(
      id: 'inventory.filters',
      page: AppTourPage.inventory,
      title: 'Filtros',
      description:
          'Veja só o que está perto da validade ou o que ficou sem catálogo.',
      targetId: AppTourTargetId.inventoryFilterChips,
    ),
    AppTourStep(
      id: 'inventory.tabs',
      page: AppTourPage.inventory,
      title: 'Produtos ou leituras',
      description:
          'Em Leituras vê cada embalagem lida, pela ordem em que entrou.',
      targetId: AppTourTargetId.inventoryModeTabs,
    ),
    AppTourStep(
      id: 'inventory.products',
      page: AppTourPage.inventory,
      title: 'Produtos',
      description:
          'Toque num produto para ver as leituras e o código da caixa. '
          '"Sem CNP" não entra no Sifarma: escreva-o no fim da lista.',
      targetId: AppTourTargetId.inventoryProductsList,
      enterActionId: AppTourActionId.showProductsTab,
    ),
    AppTourStep(
      id: 'inventory.search',
      page: AppTourPage.inventory,
      title: 'Pesquisar',
      description: 'Encontre um produto pelo nome ou pelo código.',
      targetId: AppTourTargetId.inventorySearchButton,
    ),
    AppTourStep(
      id: 'inventory.export',
      page: AppTourPage.inventory,
      title: 'Exportar',
      description: 'Quando acabar, crie aqui o ficheiro para o Sifarma.',
      targetId: AppTourTargetId.inventoryExportButton,
    ),
    AppTourStep(
      id: 'inventory.reader',
      page: AppTourPage.inventory,
      title: 'Abrir leitor',
      description: 'Toque aqui para começar a ler embalagens.',
      targetId: AppTourTargetId.inventoryScannerFab,
    ),
  ];

  static const _readerSteps = [
    AppTourStep(
      id: 'reader.camera',
      page: AppTourPage.inventory,
      title: 'Apontar',
      description:
          'Aponte ao código da embalagem; a moldura mostra se contou ou se já estava contada.',
      targetId: AppTourTargetId.inventoryScannerCamera,
      enterActionId: AppTourActionId.openScanner,
      allowBack: false,
    ),
    AppTourStep(
      id: 'reader.torch',
      page: AppTourPage.inventory,
      title: 'Lanterna',
      description: 'Com pouca luz, acenda a lanterna aqui.',
      targetId: AppTourTargetId.inventoryScannerTorchButton,
      enterActionId: AppTourActionId.openScanner,
    ),
    AppTourStep(
      id: 'reader.last_read',
      page: AppTourPage.inventory,
      title: 'Última leitura',
      description:
          'Confirme o que entrou e toque em Anular se tiver sido engano.',
      targetId: AppTourTargetId.inventoryScannerLastRead,
      enterActionId: AppTourActionId.openScanner,
    ),
    AppTourStep(
      id: 'reader.repeat',
      page: AppTourPage.inventory,
      title: 'Código de barras',
      description:
          'Escreva quantas caixas são. Se já tiver contado, vê a conta: '
          'já contadas + juntar = ficam.',
      enterActionId: AppTourActionId.openScanner,
    ),
    AppTourStep(
      id: 'reader.datamatrix',
      page: AppTourPage.inventory,
      title: 'DataMatrix',
      description:
          'O quadrado conta sozinho, caixa a caixa. Com os dois códigos à '
          'vista, a caixa conta só uma vez.',
      enterActionId: AppTourActionId.openScanner,
    ),
    AppTourStep(
      id: 'reader.counted',
      page: AppTourPage.inventory,
      title: 'Contados',
      description: 'Aqui fica cada produto contado, com o total de embalagens.',
      targetId: AppTourTargetId.inventoryProductsList,
      enterActionId: AppTourActionId.openScanner,
    ),
    AppTourStep(
      id: 'reader.close',
      page: AppTourPage.inventory,
      title: 'Fechar',
      description: 'Feche o leitor para voltar à lista do inventário.',
      targetId: AppTourTargetId.inventoryScannerFab,
      enterActionId: AppTourActionId.openScanner,
    ),
  ];

  static const _exportSteps = [
    AppTourStep(
      id: 'export.destination',
      page: AppTourPage.export,
      title: 'Destino',
      description:
          'Sifarma (TXT) já vem escolhido. Outros formatos ficam abaixo.',
      targetId: AppTourTargetId.exportFormatSection,
      allowBack: false,
    ),
    AppTourStep(
      id: 'export.options',
      page: AppTourPage.export,
      title: 'Dígitos',
      description:
          'No Sifarma: código 7 e quantidade 3. Só mude se a farmácia pedir.',
      targetId: AppTourTargetId.exportModeSection,
      optional: true,
    ),
    AppTourStep(
      id: 'export.preview',
      page: AppTourPage.export,
      title: 'Pré-visualizar',
      description: 'Abra para ver o ficheiro antes de exportar.',
      targetId: AppTourTargetId.exportPreviewSection,
    ),
    AppTourStep(
      id: 'export.save',
      page: AppTourPage.export,
      title: 'Exportar',
      description:
          'Escolha Enviar (Gmail, WhatsApp) ou Transferir para o telemóvel.',
      targetId: AppTourTargetId.exportSaveButton,
    ),
  ];

  static const _settingsSteps = [
    AppTourStep(
      id: 'settings.reader',
      page: AppTourPage.settings,
      title: 'Leitor',
      description: 'Som, vibração, lanterna e fotos das leituras.',
      targetId: AppTourTargetId.settingsReaderSection,
      allowBack: false,
    ),
    AppTourStep(
      id: 'settings.export',
      page: AppTourPage.settings,
      title: 'Exportação',
      description: 'Defina o formato preferido e os dígitos do Sifarma.',
      targetId: AppTourTargetId.settingsExportSection,
    ),
    AppTourStep(
      id: 'settings.profiles',
      page: AppTourPage.settings,
      title: 'Perfis de ficheiro',
      description:
          'Crie um perfil se outro programa precisar de um ficheiro diferente.',
      targetId: AppTourTargetId.settingsProfilesSection,
    ),
    AppTourStep(
      id: 'settings.expiry',
      page: AppTourPage.settings,
      title: 'Validades',
      description:
          'Escolha com quantos dias de antecedência um produto aparece a expirar.',
      targetId: AppTourTargetId.settingsExpirySection,
    ),
    AppTourStep(
      id: 'settings.data',
      page: AppTourPage.settings,
      title: 'Dados e cópias',
      description: 'Importe o catálogo de produtos e faça cópias de segurança.',
      targetId: AppTourTargetId.settingsDataSection,
    ),
    AppTourStep(
      id: 'settings.replay',
      page: AppTourPage.settings,
      title: 'Tutorial',
      description: 'Reveja aqui o tutorial geral sempre que quiser.',
      targetId: AppTourTargetId.settingsTourReplayButton,
    ),
  ];

  static const _productDetailSteps = [
    AppTourStep(
      id: 'product_detail.identify',
      page: AppTourPage.productDetail,
      title: 'Identificar',
      description: 'Produto sem nome? Preencha os dados ou fotografe a caixa.',
      targetId: AppTourTargetId.productDetailIdentifyActions,
      allowBack: false,
      optional: true,
    ),
    AppTourStep(
      id: 'product_detail.metadata',
      page: AppTourPage.productDetail,
      title: 'Dados do produto',
      description: 'O nome, quantas caixas contou e os códigos CNP e EAN.',
      targetId: AppTourTargetId.productDetailMetadataCard,
    ),
    AppTourStep(
      id: 'product_detail.code',
      page: AppTourPage.productDetail,
      title: 'Código da caixa',
      description:
          'Refeito a partir da leitura. O leitor do Sifarma lê-o no ecrã '
          'e mostra o CNP.',
    ),
    AppTourStep(
      id: 'product_detail.links',
      page: AppTourPage.productDetail,
      title: 'Mais informação',
      description: 'Folheto, RCM, dados em falta e de onde vieram os dados.',
      targetId: AppTourTargetId.productDetailExternalLinksRow,
    ),
    AppTourStep(
      id: 'product_detail.reads',
      page: AppTourPage.productDetail,
      title: 'Leituras',
      description:
          'Cada embalagem lida. Toque numa para ver o lote, a validade e a foto.',
      targetId: AppTourTargetId.productDetailTimelineList,
    ),
    AppTourStep(
      id: 'product_detail.delete',
      page: AppTourPage.productDetail,
      title: 'Apagar leitura',
      description: 'Toque no caixote para retirar uma leitura errada.',
      targetId: AppTourTargetId.productDetailDeleteAction,
      optional: true,
    ),
  ];

  List<AppTourStep> _finishLabel(List<AppTourStep> steps, String label) {
    if (steps.isEmpty) {
      return steps;
    }
    return [
      ...steps.take(steps.length - 1),
      steps.last.copyWith(nextLabel: label),
    ];
  }

  /// Os passos opcionais só ficam se o alvo já estiver no ecrã e tiver
  /// tamanho (por exemplo, as opções do Sifarma só existem com Sifarma).
  bool _isStepAvailableNow(AppTourStep step) {
    final targetId = step.targetId;
    if (!step.optional || targetId == null) {
      return true;
    }
    final context = targets.contextOf(targetId);
    if (context == null || !context.mounted) {
      return false;
    }
    final box = context.findRenderObject();
    return box is RenderBox &&
        box.hasSize &&
        box.size.width > 0 &&
        box.size.height > 0;
  }

  Future<void> _activateStep(int index) async {
    if (index < 0 || index >= value.steps.length) {
      await complete();
      return;
    }

    value = value.copyWith(isBusy: true, stepIndex: index);
    final step = value.steps[index];

    FocusManager.instance.primaryFocus?.unfocus();
    await _waitForFrames(1);
    // O tutorial de um ecrã não sai dele.
    if (value.origin != AppTourStartOrigin.pageHelp) {
      await _navigateForStep(step);
    }
    if (step.enterActionId != null) {
      final action = _actions[step.enterActionId!];
      if (action != null) {
        await action();
      }
    }
    if (step.targetId != null) {
      await waitForTarget(step.targetId!);
    }

    if (value.isActive) {
      value = value.copyWith(isBusy: false, stepIndex: index);
    }
  }

  Future<void> _navigateForStep(AppTourStep step) async {
    switch (step.page) {
      case AppTourPage.sessions:
        await _goToSessionsRoot();
        return;
      case AppTourPage.inventory:
        await _openInventoryIfPossible();
        return;
      case AppTourPage.export:
        if (_visiblePage != AppTourPage.export) {
          await _openInventoryIfPossible();
        } else {
          await _waitForFrames();
        }
        return;
      case AppTourPage.settings:
        await _openSettingsPage();
        return;
      case AppTourPage.productDetail:
        await _openProductDetailIfPossible();
        return;
    }
  }

  Future<void> _goToSessionsRoot() async {
    final navigator = navigatorKey.currentState;
    if (navigator == null) {
      return;
    }
    navigator.popUntil((route) => route.isFirst);
    _visiblePage = AppTourPage.sessions;
    await _waitForFrames();
  }

  Future<void> _openInventoryIfPossible() async {
    if (_visiblePage == AppTourPage.inventory) {
      await _waitForFrames();
      return;
    }

    await _goToSessionsRoot();
    final navigator = navigatorKey.currentState;
    if (navigator == null) {
      return;
    }

    final sessions = await repository.listSessions();
    if (sessions.isEmpty) {
      return;
    }

    final session = sessions.first;
    navigator.push(
      MaterialPageRoute(
        builder: (_) => InventoryPage(
          repository: repository,
          exporter: exporter,
          backupService: backupService,
          enrichmentService: enrichmentService,
          catalogImporter: catalogImporter,
          catalogRepository: catalogRepository,
          session: session,
        ),
      ),
    );
    _visiblePage = AppTourPage.inventory;
    await _waitForFrames(4);
  }

  Future<void> _openSettingsPage() async {
    if (_visiblePage == AppTourPage.settings) {
      await _waitForFrames();
      return;
    }
    await _goToSessionsRoot();
    final navigator = navigatorKey.currentState;
    if (navigator == null) {
      return;
    }
    navigator.push(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          inventoryRepository: repository,
          backupService: backupService,
          catalogImporter: catalogImporter,
          catalogRepository: catalogRepository,
        ),
      ),
    );
    _visiblePage = AppTourPage.settings;
    await _waitForFrames(4);
  }

  Future<void> _openProductDetailIfPossible() async {
    if (_visiblePage == AppTourPage.productDetail) {
      await _waitForFrames();
      return;
    }
    await _openInventoryIfPossible();
    final navigator = navigatorKey.currentState;
    if (navigator == null) {
      return;
    }
    final sessions = await repository.listSessions();
    if (sessions.isEmpty) {
      return;
    }
    final items = await repository.listItems(sessions.first.id);
    if (items.isEmpty) {
      return;
    }
    navigator.push(
      MaterialPageRoute(
        builder: (_) => ProductDetailPage(
          repository: repository,
          enrichmentService: enrichmentService,
          session: sessions.first,
          item: items.first,
        ),
      ),
    );
    _visiblePage = AppTourPage.productDetail;
    await _waitForFrames(4);
  }

  @visibleForTesting
  Future<bool> waitForTarget(
    AppTourTargetId targetId, {
    int maxAttempts = 20,
  }) async {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!value.isActive) {
        return false; // Tutorial fechado entretanto.
      }
      final context = targets.contextOf(targetId);
      if (context != null && context.mounted) {
        // Com tempo limite: se a página reconstrói a meio (ex.: Definições,
        // que atualiza o estado da instalação a cada segundo), a animação
        // pode nunca dizer que acabou e o tutorial ficava preso.
        try {
          await Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 220),
          ).timeout(const Duration(milliseconds: 600));
        } catch (_) {}
        await _waitForFrames();
        return true;
      }
      await _waitForFrames();
    }
    return false;
  }

  Future<void> _waitForFrames([int count = 2]) async {
    for (var i = 0; i < count; i++) {
      try {
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 200),
        );
      } on TimeoutException {
        // Sem frames (separador em segundo plano): segue na mesma.
      }
    }
  }
}
