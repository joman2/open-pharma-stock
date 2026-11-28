import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../../../app/backup/app_backup_service.dart';
import '../../../app/qa/app_qa_controller.dart';
import '../../../app/qa/app_qa_scope.dart';
import '../../../app/settings/settings_scope.dart';
import '../../../app/settings/settings_page.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/ui/motion.dart';
import '../../../app/tour/app_tour_targets.dart';
import '../../../app/tour/app_tour_scope.dart';
import '../../../l10n/localized_text.dart';
import '../../../export/inventory_exporter.dart';
import '../domain/inventory_repository.dart';
import '../domain/models.dart';
import '../../medication_catalog/data/catalog_csv_importer.dart';
import '../../medication_catalog/domain/medication_catalog_repository.dart';
import '../../medication_catalog/domain/medication_enrichment_service.dart';
import 'inventory_page.dart';

class SessionsPage extends StatefulWidget {
  const SessionsPage({
    super.key,
    required this.repository,
    required this.exporter,
    required this.backupService,
    required this.catalogImporter,
    required this.catalogRepository,
    required this.enrichmentService,
  });

  final InventoryRepository repository;
  final InventoryExporter exporter;
  final AppBackupService backupService;
  final CatalogCsvImporter catalogImporter;
  final MedicationCatalogRepository catalogRepository;
  final MedicationEnrichmentService enrichmentService;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  final List<InventorySession> _sessions = [];
  AppQaController? _qaController;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextQaController = AppQaScope.maybeOf(context);
    if (_qaController == nextQaController) {
      return;
    }
    _qaController?.unregisterAction(AppQaActionId.sessionsReload);
    _qaController?.unregisterAction(AppQaActionId.sessionsOpenSettings);
    _qaController?.unregisterAction(AppQaActionId.sessionsOpenFirstSession);
    _qaController = nextQaController;
    _qaController?.registerAction(
      AppQaActionId.sessionsReload,
      (_) => _loadSessions(),
    );
    _qaController?.registerAction(AppQaActionId.sessionsOpenSettings, (
      _,
    ) async {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SettingsPage(
            inventoryRepository: widget.repository,
            backupService: widget.backupService,
            catalogImporter: widget.catalogImporter,
            catalogRepository: widget.catalogRepository,
          ),
        ),
      );
    });
    _qaController?.registerAction(AppQaActionId.sessionsOpenFirstSession, (
      _,
    ) async {
      await _loadSessions();
      if (!mounted || _sessions.isEmpty) {
        return;
      }
      final session = _sessions.first;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InventoryPage(
            repository: widget.repository,
            exporter: widget.exporter,
            backupService: widget.backupService,
            enrichmentService: widget.enrichmentService,
            catalogImporter: widget.catalogImporter,
            catalogRepository: widget.catalogRepository,
            session: session,
          ),
        ),
      );
    });
  }

  Future<void> _loadSessions() async {
    try {
      final sessions = await widget.repository.listSessions();
      if (!mounted) {
        return;
      }
      setState(() {
        _sessions
          ..clear()
          ..addAll(sessions);
      });
    } catch (error, stack) {
      debugPrint('Erro ao listar sessoes: $error');
      debugPrintStack(stackTrace: stack);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(r'Falha ao carregar inventários: $error', {
                'error': error,
              }),
            ),
          ),
        );
    }
  }

  Future<void> _openNewSessionPage() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NewSessionPage(repository: widget.repository),
      ),
    );
    if (created == true) {
      await _loadSessions();
    }
  }

  Future<void> _confirmDelete(InventorySession session) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          title: const Text('Apagar inventário'),
          content: Text(
            context.trFormat(
              r'Tem a certeza que deseja apagar "$name"? Todos os eventos serão removidos.',
              {'name': session.name},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Apagar'),
            ),
          ],
        );
      },
    );
    if (confirm != true) {
      return;
    }
    await widget.repository.deleteSession(session.id);
    await _loadSessions();
  }

  Future<_SessionStats> _loadSessionStats(String sessionId) async {
    final items = await widget.repository.listItems(sessionId);
    final events = await widget.repository.listRecentEvents(
      sessionId,
      limit: 500,
    );
    return _SessionStats(products: items.length, reads: events.length);
  }

  @override
  void dispose() {
    _qaController?.unregisterAction(AppQaActionId.sessionsReload);
    _qaController?.unregisterAction(AppQaActionId.sessionsOpenSettings);
    _qaController?.unregisterAction(AppQaActionId.sessionsOpenFirstSession);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              onRefresh: _loadSessions,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  context.s(18),
                  context.s(18),
                  context.s(18),
                  context.s(132),
                ),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'open-pharma-stock',
                              style: theme.textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                      TourTargetAnchor(
                        targetId: AppTourTargetId.sessionsSettingsButton,
                        child: IconButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SettingsPage(
                                  inventoryRepository: widget.repository,
                                  backupService: widget.backupService,
                                  catalogImporter: widget.catalogImporter,
                                  catalogRepository: widget.catalogRepository,
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.settings_outlined),
                          tooltip: context.tr('Definições'),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: context.s(24)),
                  Text('Inventários', style: theme.textTheme.headlineSmall),
                  SizedBox(height: context.s(4)),
                  Text(
                    'Escolha onde vai contar.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  SizedBox(height: context.s(20)),
                  TourTargetAnchor(
                    targetId: AppTourTargetId.sessionsSessionList,
                    child: _sessions.isEmpty
                        ? Card(
                            child: Padding(
                              padding: EdgeInsets.all(context.s(28)),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.inventory_2_outlined,
                                    size: context.s(54),
                                    color: context.palette.textMuted,
                                  ),
                                  SizedBox(height: context.s(16)),
                                  Text(
                                    'Ainda não há inventários',
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  SizedBox(height: context.s(10)),
                                  Text(
                                    'Crie a primeiro inventário para começar a contar embalagens.',
                                    style: theme.textTheme.bodyMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Column(
                            children: _sessions.asMap().entries.map((entry) {
                              final index = entry.key;
                              final session = entry.value;
                              final card = Padding(
                                padding: EdgeInsets.only(bottom: context.s(16)),
                                child: FutureBuilder<_SessionStats>(
                                  future: _loadSessionStats(session.id),
                                  builder: (context, snapshot) {
                                    final stats =
                                        snapshot.data ??
                                        const _SessionStats(
                                          products: 0,
                                          reads: 0,
                                        );
                                    return _SessionCard(
                                      session: session,
                                      stats: stats,
                                      onOpen: () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => InventoryPage(
                                              repository: widget.repository,
                                              exporter: widget.exporter,
                                              backupService:
                                                  widget.backupService,
                                              enrichmentService:
                                                  widget.enrichmentService,
                                              catalogImporter:
                                                  widget.catalogImporter,
                                              catalogRepository:
                                                  widget.catalogRepository,
                                              session: session,
                                            ),
                                          ),
                                        );
                                      },
                                      onDelete: () => _confirmDelete(session),
                                    );
                                  },
                                ),
                              );
                              if (index == 0) {
                                return TourTargetAnchor(
                                  targetId:
                                      AppTourTargetId.sessionsFirstSessionCard,
                                  child: card,
                                );
                              }
                              return card;
                            }).toList(),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: EdgeInsets.fromLTRB(
          context.s(18),
          context.s(8),
          context.s(18),
          context.s(14),
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextButton.icon(
                  onPressed: () =>
                      AppTourScope.maybeOf(context)?.startManualTour(),
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Rever tutorial'),
                ),
                TourTargetAnchor(
                  targetId: AppTourTargetId.sessionsNewSessionFab,
                  child: FilledButton.icon(
                    onPressed: _openNewSessionPage,
                    icon: const Icon(Icons.add),
                    label: const Text('Novo inventário'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class NewSessionPage extends StatefulWidget {
  const NewSessionPage({super.key, required this.repository});

  final InventoryRepository repository;

  @override
  State<NewSessionPage> createState() => _NewSessionPageState();
}

class _NewSessionPageState extends State<NewSessionPage> {
  final TextEditingController _controller = TextEditingController();

  /// Locais habituais; cada um ganha a próxima letra livre (A, B, C...).
  static const _places = [
    'Prateleira',
    'Frigorífico',
    'Balcão',
    'Armazém',
    'Montra',
    'Gaveta',
  ];
  List<String> _suggestions = [for (final p in _places) '$p A'];
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSuggestions());
  }

  Future<void> _loadSuggestions() async {
    final sessions = await widget.repository.listSessions();
    if (!mounted) return;
    setState(() {
      _suggestions = suggestInventoryNames(
        _places,
        sessions.map((s) => s.name),
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _controller.text.trim();
    if (name.isEmpty || _isSaving) {
      return;
    }
    setState(() {
      _isSaving = true;
    });
    try {
      final defaultQuantityPrompt = SettingsScope.of(
        context,
      ).value.barcodeQuantityPromptByDefault;
      await widget.repository.createSession(
        name,
        barcodeQuantityPromptEnabled: defaultQuantityPrompt,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.trFormat(r'Não foi possível criar: $error', {
                'error': error,
              }),
            ),
          ),
        );
      setState(() {
        _isSaving = false;
      });
    }
  }

  void _pick(String suggestion) {
    _controller.text = suggestion;
    _controller.selection = TextSelection.collapsed(offset: suggestion.length);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = _controller.text.trim().isNotEmpty;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.s(18),
            context.s(14),
            context.s(18),
            context.s(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Voltar',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  SizedBox(width: context.s(6)),
                  Text('Novo inventário', style: theme.textTheme.headlineSmall),
                ],
              ),
              SizedBox(height: context.s(28)),
              TextField(
                controller: _controller,
                autofocus: false,
                textInputAction: TextInputAction.done,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: context.tr('Nome'),
                  hintText: context.tr('Ex.: Prateleira A'),
                ),
              ),
              SizedBox(height: context.s(16)),
              _FadedChipRow(
                children: [
                  for (final suggestion in _suggestions)
                    Pressable(
                      child: ChoiceChip(
                        label: Text(suggestion, maxLines: 1),
                        selected: _controller.text.trim() == suggestion,
                        onSelected: (_) => _pick(suggestion),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Pressable(
                child: FilledButton(
                  onPressed: _isSaving || !ready ? null : _submit,
                  child: Text(_isSaving ? 'A criar…' : 'Começar', maxLines: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Próximo nome livre para cada local: "Prateleira A" já existe → sugere
/// "Prateleira B", e assim por diante.
List<String> suggestInventoryNames(
  List<String> places,
  Iterable<String> existingNames,
) {
  final used = existingNames.map((n) => n.trim().toLowerCase()).toSet();
  return [
    for (final place in places)
      () {
        for (var i = 0; i < 26; i++) {
          final name = '$place ${String.fromCharCode(65 + i)}';
          if (!used.contains(name.toLowerCase())) return name;
        }
        return '$place ${used.length + 1}';
      }(),
  ];
}

/// Linha de chips que desliza na horizontal, com as pontas a desvanecer
/// para mostrar que há mais.
class _FadedChipRow extends StatelessWidget {
  const _FadedChipRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ShaderMask(
        shaderCallback: (bounds) => const LinearGradient(
          colors: [
            Colors.transparent,
            Colors.black,
            Colors.black,
            Colors.transparent,
          ],
          stops: [0, 0.05, 0.9, 1],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemCount: children.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, index) => Center(child: children[index]),
        ),
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.session,
    required this.stats,
    required this.onOpen,
    required this.onDelete,
  });

  final InventorySession session;
  final _SessionStats stats;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(context.s(14)),
        onTap: onOpen,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.s(12),
            context.s(14),
            context.s(12),
            context.s(18),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    SizedBox(height: context.s(5)),
                    Text(
                      context.trFormat(r'$date • $products produtos', {
                        'date': _formatDate(session.updatedAt),
                        'products': stats.products,
                      }),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    SizedBox(height: context.s(4)),
                    Text(
                      context.trFormat(r'$reads leituras', {
                        'reads': stats.reads,
                      }),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Column(
                children: [
                  PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'delete') {
                        onDelete();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Apagar inventário'),
                      ),
                    ],
                    icon: const Icon(Icons.more_vert),
                  ),
                  SizedBox(height: context.s(4)),
                  Icon(
                    Icons.chevron_right,
                    color: context.palette.textMuted,
                    size: context.s(24),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime value) {
    final date = value.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$day/$month/${date.year}';
  }
}

class _SessionStats {
  const _SessionStats({required this.products, required this.reads});

  final int products;
  final int reads;
}
