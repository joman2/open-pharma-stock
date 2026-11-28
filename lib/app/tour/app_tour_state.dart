import 'package:flutter/foundation.dart';

import 'app_tour_targets.dart';

enum AppTourPage { sessions, inventory, export, settings, productDetail }

/// Como o tutorial começou: sozinho na primeira visita, pelo botão
/// "Ver tutorial novamente" ou pelo botão de ajuda ("?") de um ecrã.
enum AppTourStartOrigin { automatic, manualReplay, pageHelp }

/// Tutoriais disponíveis: o geral e um por ecrã.
enum AppTourTopic {
  general,
  sessions,
  inventory,
  reader,
  export,
  settings,
  productDetail,
}

enum AppTourActionId { openScanner, closeScanner, showProductsTab, openExport }

@immutable
class AppTourStep {
  const AppTourStep({
    required this.id,
    required this.page,
    required this.title,
    required this.description,
    this.targetId,
    this.enterActionId,
    this.allowBack = true,
    this.nextLabel = 'Seguinte',
    this.optional = false,
  });

  final String id;
  final AppTourPage page;
  final String title;
  final String description;
  final AppTourTargetId? targetId;
  final AppTourActionId? enterActionId;
  final bool allowBack;
  final String nextLabel;

  /// Passo que só aparece se o alvo estiver visível quando o tutorial do
  /// ecrã começa (por exemplo, opções que dependem do destino escolhido).
  final bool optional;

  AppTourStep copyWith({String? nextLabel}) {
    return AppTourStep(
      id: id,
      page: page,
      title: title,
      description: description,
      targetId: targetId,
      enterActionId: enterActionId,
      allowBack: allowBack,
      nextLabel: nextLabel ?? this.nextLabel,
      optional: optional,
    );
  }
}

@immutable
class AppTourState {
  const AppTourState({
    this.isActive = false,
    this.isBusy = false,
    this.stepIndex = 0,
    this.steps = const <AppTourStep>[],
    this.origin,
  });

  final bool isActive;
  final bool isBusy;
  final int stepIndex;
  final List<AppTourStep> steps;
  final AppTourStartOrigin? origin;

  AppTourStep? get currentStep {
    if (!isActive || stepIndex < 0 || stepIndex >= steps.length) {
      return null;
    }
    return steps[stepIndex];
  }

  bool get hasPrevious => isActive && stepIndex > 0;

  AppTourState copyWith({
    bool? isActive,
    bool? isBusy,
    int? stepIndex,
    List<AppTourStep>? steps,
    AppTourStartOrigin? origin,
    bool clearOrigin = false,
  }) {
    return AppTourState(
      isActive: isActive ?? this.isActive,
      isBusy: isBusy ?? this.isBusy,
      stepIndex: stepIndex ?? this.stepIndex,
      steps: steps ?? this.steps,
      origin: clearOrigin ? null : (origin ?? this.origin),
    );
  }
}
