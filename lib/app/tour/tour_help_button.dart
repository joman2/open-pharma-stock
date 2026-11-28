import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'app_tour_scope.dart';
import 'app_tour_state.dart';
import 'app_tour_targets.dart';

/// Botão "?" do cabeçalho: abre o tutorial do ecrã atual.
class TourHelpButton extends StatelessWidget {
  const TourHelpButton({super.key, required this.topic, this.targetId});

  final AppTourTopic topic;

  /// Alvo opcional, para o tutorial geral poder apontar para este botão.
  final AppTourTargetId? targetId;

  @override
  Widget build(BuildContext context) {
    final controller = AppTourScope.maybeOf(context);
    final button = IconButton(
      tooltip: context.tr('Ajuda'),
      onPressed: controller == null
          ? null
          : () => controller.startPageTour(topic),
      icon: const Icon(Icons.help_outline),
    );
    final id = targetId;
    if (id == null) {
      return button;
    }
    return TourTargetAnchor(targetId: id, child: button);
  }
}
