import 'package:flutter/material.dart';

import 'app_tour_scope.dart';

enum AppTourTargetId {
  sessionsHelpButton,
  sessionsSettingsButton,
  sessionsNewSessionFab,
  sessionsSessionList,
  inventorySearchButton,
  inventoryExportButton,
  inventoryScannerFab,
  inventorySummaryStrip,
  inventoryFilterChips,
  inventoryModeTabs,
  inventoryProductsList,
  inventoryScannerCamera,
  inventoryScannerTorchButton,
  inventoryScannerLastRead,
  settingsReaderSection,
  settingsExportSection,
  settingsProfilesSection,
  settingsExpirySection,
  settingsDataSection,
  settingsTourReplayButton,
  productDetailIdentifyActions,
  productDetailMetadataCard,
  productDetailExternalLinksRow,
  productDetailTimelineList,
  productDetailDeleteAction,
  exportFormatSection,
  exportModeSection,
  exportPreviewSection,
  exportSaveButton,
}

class AppTourTargets {
  AppTourTargets()
    : _keys = {
        for (final id in AppTourTargetId.values)
          id: GlobalKey(debugLabel: id.name),
      };

  final Map<AppTourTargetId, GlobalKey> _keys;

  GlobalKey keyOf(AppTourTargetId id) => _keys[id]!;

  BuildContext? contextOf(AppTourTargetId id) => keyOf(id).currentContext;

  /// Posição do alvo no ecrã, ou null se não estiver visível. Nunca lança:
  /// é chamada a cada imagem e um erro aqui pararia o desenho da app.
  Rect? rectOf(AppTourTargetId id) {
    try {
      return _rectOf(id);
    } catch (_) {
      return null;
    }
  }

  Rect? _rectOf(AppTourTargetId id) {
    final context = contextOf(id);
    if (context == null || !context.mounted) {
      return null;
    }
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    Rect? visibleRect = MatrixUtils.transformRect(
      renderObject.getTransformTo(null),
      Offset.zero & renderObject.size,
    );
    RenderObject child = renderObject;
    RenderObject? ancestor = renderObject.parent;
    while (visibleRect != null && ancestor != null) {
      final clip = ancestor.describeApproximatePaintClip(child);
      if (clip != null) {
        final globalClip = MatrixUtils.transformRect(
          ancestor.getTransformTo(null),
          clip,
        );
        visibleRect = visibleRect.intersect(globalClip);
        if (visibleRect.isEmpty) {
          return null;
        }
      }
      child = ancestor;
      ancestor = ancestor.parent;
    }
    return visibleRect;
  }
}

class TourTargetAnchor extends StatelessWidget {
  const TourTargetAnchor({
    super.key,
    required this.targetId,
    required this.child,
  });

  final AppTourTargetId targetId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = AppTourScope.maybeOf(context);
    if (controller == null) {
      return child;
    }
    return SizedBox(key: controller.targets.keyOf(targetId), child: child);
  }
}
