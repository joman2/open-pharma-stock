import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../../l10n/localized_text.dart';
import 'app_tour_controller.dart';
import 'app_tour_scope.dart';
import 'app_tour_state.dart';

class AppTourOverlay extends StatefulWidget {
  const AppTourOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<AppTourOverlay> createState() => _AppTourOverlayState();
}

class _AppTourOverlayState extends State<AppTourOverlay>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  Rect? _trackedTargetRect;
  bool _geometryCallbackPending = false;
  AppTourController? _controller;
  late final AnimationController _geometryController;
  Rect? _geometryBegin;
  Rect? _geometryEnd;

  /// Segue o alvo a cada imagem enquanto o tutorial está ativo: páginas a
  /// entrar, secções a abrir ou listas a deslizar mudam a posição depois de
  /// o passo começar, e a moldura tem de acompanhar.
  /// Verifica a posição em cada imagem que já é desenhada (transições,
  /// scroll, animações), sem pedir imagens extra: com o ecrã parado não
  /// gasta nada.
  bool _followPending = false;

  void _followTarget(Duration timeStamp) {
    try {
      _followTargetUnsafe();
    } catch (_) {
      // Nunca interromper o desenho da app por causa do tutorial.
    }
  }

  void _followTargetUnsafe() {
    final controller = _controller;
    final step = controller?.value.currentStep;
    if (!mounted || controller == null || !controller.value.isActive) {
      return;
    }
    final rect = step?.targetId == null
        ? null
        : controller.targets.rectOf(step!.targetId!);
    final tracked = _trackedTargetRect;
    final moved = rect == null || tracked == null
        ? rect != tracked
        : (rect.left - tracked.left).abs() > 0.5 ||
              (rect.top - tracked.top).abs() > 0.5 ||
              (rect.width - tracked.width).abs() > 0.5 ||
              (rect.height - tracked.height).abs() > 0.5;
    if (!moved || _followPending) return;
    _followPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followPending = false;
      if (!mounted) return;
      _trackedTargetRect = rect;
      if (_geometryController.isAnimating && rect != null) {
        _geometryEnd = rect;
      } else {
        _geometryBegin = null;
        _geometryEnd = null;
        setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SchedulerBinding.instance.addPersistentFrameCallback(_followTarget);
    _geometryController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 180),
        )..addListener(() {
          if (mounted) {
            setState(() {});
          }
        });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _geometryController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final controller = _controller;
    if (controller != null) {
      _trackGeometry(
        controller,
        controller.value,
        _trackedTargetRect,
        MediaQuery.maybeOf(context)?.disableAnimations ?? false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppTourScope.maybeOf(context);
    if (controller == null) {
      return widget.child;
    }
    _controller = controller;

    return ValueListenableBuilder<AppTourState>(
      valueListenable: controller,
      builder: (context, state, _) {
        final step = state.currentStep;
        final currentTargetRect = step?.targetId == null
            ? null
            : controller.targets.rectOf(step!.targetId!);
        final animationsDisabled = MediaQuery.disableAnimationsOf(context);
        _trackGeometry(
          controller,
          state,
          currentTargetRect,
          animationsDisabled,
        );
        final targetRect = _animatedTargetRect ?? currentTargetRect;
        final animationDuration = animationsDisabled
            ? Duration.zero
            : const Duration(milliseconds: 180);

        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (state.isActive && step != null) ...[
              IgnorePointer(
                child: CustomPaint(
                  painter: _TourScrimPainter(highlightRect: targetRect),
                  child: const SizedBox.expand(),
                ),
              ),
              const ModalBarrier(dismissible: false, color: Colors.transparent),
              if (targetRect != null)
                Positioned.fromRect(
                  rect: targetRect.inflate(8),
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppPalette.accent, width: 2),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x4419C6B4),
                            blurRadius: 12,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              _TourStepCard(
                step: step,
                stepIndex: state.stepIndex,
                stepCount: state.steps.length,
                targetRect: targetRect,
                isBusy: state.isBusy,
                animationDuration: animationDuration,
                canGoBack: step.allowBack && state.hasPrevious,
                onBack: controller.previous,
                onNext: state.stepIndex == state.steps.length - 1
                    ? controller.complete
                    : controller.next,
                onSkip: controller.skip,
              ),
            ],
          ],
        );
      },
    );
  }

  void _trackGeometry(
    AppTourController controller,
    AppTourState state,
    Rect? currentTargetRect,
    bool animationsDisabled,
  ) {
    if (_geometryCallbackPending || !state.isActive) {
      return;
    }
    _geometryCallbackPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _geometryCallbackPending = false;
      if (!mounted) {
        return;
      }
      final activeState = controller.value;
      final activeStep = activeState.currentStep;
      final nextRect = activeStep?.targetId == null
          ? null
          : controller.targets.rectOf(activeStep!.targetId!);
      _animateTo(nextRect, animationsDisabled);
    });
  }

  Rect? get _animatedTargetRect {
    if (_geometryBegin == null || _geometryEnd == null) {
      return _trackedTargetRect;
    }
    return Rect.lerp(_geometryBegin, _geometryEnd, _geometryController.value);
  }

  void _animateTo(Rect? nextRect, bool animationsDisabled) {
    final currentRect = _animatedTargetRect;
    if (nextRect == _trackedTargetRect && !_geometryController.isAnimating) {
      return;
    }
    // Já a caminho deste sítio: não recomeçar (cada imagem da animação
    // reconstrói o tutorial e recomeçar deixava a moldura parada no início).
    if (_geometryController.isAnimating && nextRect == _geometryEnd) {
      return;
    }
    _trackedTargetRect = nextRect;
    if (animationsDisabled || currentRect == null || nextRect == null) {
      _geometryController.stop();
      _geometryBegin = null;
      _geometryEnd = null;
      if (mounted) {
        setState(() {});
      }
      return;
    }
    _geometryBegin = currentRect;
    _geometryEnd = nextRect;
    _geometryController.forward(from: 0);
  }
}

class _TourStepCard extends StatelessWidget {
  const _TourStepCard({
    required this.step,
    required this.stepIndex,
    required this.stepCount,
    required this.targetRect,
    required this.isBusy,
    required this.animationDuration,
    required this.canGoBack,
    required this.onBack,
    required this.onNext,
    required this.onSkip,
  });

  final AppTourStep step;
  final int stepIndex;
  final int stepCount;
  final Rect? targetRect;
  final bool isBusy;
  final Duration animationDuration;
  final bool canGoBack;
  final Future<void> Function() onBack;
  final Future<void> Function() onNext;
  final Future<void> Function() onSkip;

  static final FocusNode _skipFocusNode = FocusNode(
    debugLabel: 'tourSkipButton',
  );
  static final FocusNode _backFocusNode = FocusNode(
    debugLabel: 'tourBackButton',
  );
  static final FocusNode _nextFocusNode = FocusNode(
    debugLabel: 'tourNextButton',
  );

  @override
  Widget build(BuildContext context) {
    final handleKeysLocally =
        Theme.of(context).platform != TargetPlatform.android;
    final mediaQuery = MediaQuery.of(context);
    final safeTop = mediaQuery.padding.top + 12;
    final safeBottom =
        math.max(mediaQuery.padding.bottom, mediaQuery.viewInsets.bottom) + 12;

    return Positioned.fill(
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: safeBottom),
        duration: animationDuration,
        curve: Curves.easeOutCubic,
        builder: (context, animatedSafeBottom, child) =>
            CustomSingleChildLayout(
              delegate: _TourCardLayoutDelegate(
                targetRect: targetRect,
                safeTop: safeTop,
                safeBottom: animatedSafeBottom,
              ),
              child: child,
            ),
        child: AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: Focus(
            autofocus: true,
            canRequestFocus: true,
            onKeyEvent: (node, event) {
              if (!handleKeysLocally || event is! KeyDownEvent || isBusy) {
                return KeyEventResult.ignored;
              }

              final key = event.logicalKey;
              if (_isNextKey(key)) {
                onNext();
                return KeyEventResult.handled;
              }
              if (canGoBack && _isPreviousKey(key)) {
                onBack();
                return KeyEventResult.handled;
              }
              if (_isSkipKey(key)) {
                onSkip();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Shortcuts(
                shortcuts: handleKeysLocally
                    ? const <ShortcutActivator, Intent>{
                        SingleActivator(LogicalKeyboardKey.enter):
                            ActivateIntent(),
                        SingleActivator(LogicalKeyboardKey.numpadEnter):
                            ActivateIntent(),
                        SingleActivator(LogicalKeyboardKey.select):
                            ActivateIntent(),
                        SingleActivator(LogicalKeyboardKey.gameButtonA):
                            ActivateIntent(),
                      }
                    : const <ShortcutActivator, Intent>{},
                child: Material(
                  color: AppPalette.backgroundRaised,
                  elevation: 16,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                context.trFormat(r'Passo $current de $total', {
                                  'current': stepIndex + 1,
                                  'total': stepCount,
                                }),
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ),
                            TextButton(
                              focusNode: _skipFocusNode,
                              onPressed: isBusy ? null : () => onSkip(),
                              child: const Text('Ignorar'),
                            ),
                          ],
                        ),
                        if (isBusy) ...[
                          const SizedBox(height: 2),
                          const LinearProgressIndicator(minHeight: 3),
                        ],
                        const SizedBox(height: 4),
                        Flexible(
                          fit: FlexFit.loose,
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  step.title,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  step.description,
                                  style: Theme.of(context).textTheme.bodyLarge,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (canGoBack) ...[
                              Expanded(
                                child: OutlinedButton(
                                  focusNode: _backFocusNode,
                                  onPressed: isBusy ? null : () => onBack(),
                                  child: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Anterior', maxLines: 1),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: FilledButton(
                                autofocus: true,
                                focusNode: _nextFocusNode,
                                onPressed: isBusy ? null : () => onNext(),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    context.tr(step.nextLabel),
                                    maxLines: 1,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _isNextKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.arrowRight;
  }

  bool _isPreviousKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.browserBack;
  }

  bool _isSkipKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace;
  }
}

class _TourCardLayoutDelegate extends SingleChildLayoutDelegate {
  const _TourCardLayoutDelegate({
    required this.targetRect,
    required this.safeTop,
    required this.safeBottom,
  });

  final Rect? targetRect;
  final double safeTop;
  final double safeBottom;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final safeHeight = math.max(
      0.0,
      constraints.maxHeight - safeTop - safeBottom,
    );
    return BoxConstraints(
      maxWidth: math.max(0.0, math.min(constraints.maxWidth - 32, 420.0)),
      maxHeight: safeHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = ((size.width - childSize.width) / 2)
        .clamp(16.0, math.max(16.0, size.width - childSize.width - 16.0))
        .toDouble();
    final minTop = safeTop;
    final maxTop = math.max(
      minTop,
      size.height - safeBottom - childSize.height,
    );
    if (targetRect == null) {
      return Offset(
        left,
        ((size.height - childSize.height) / 2).clamp(minTop, maxTop).toDouble(),
      );
    }

    const gap = 20.0;
    final below = targetRect!.bottom + gap;
    final above = targetRect!.top - gap - childSize.height;
    final canFitBelow = below + childSize.height <= size.height - safeBottom;
    final canFitAbove = above >= safeTop;
    final top = canFitBelow || !canFitAbove ? below : above;
    return Offset(left, top.clamp(minTop, maxTop).toDouble());
  }

  @override
  bool shouldRelayout(covariant _TourCardLayoutDelegate oldDelegate) {
    return oldDelegate.targetRect != targetRect ||
        oldDelegate.safeTop != safeTop ||
        oldDelegate.safeBottom != safeBottom;
  }
}

class _TourScrimPainter extends CustomPainter {
  const _TourScrimPainter({required this.highlightRect});

  final Rect? highlightRect;

  @override
  void paint(Canvas canvas, Size size) {
    final overlay = Paint()..color = Colors.black.withValues(alpha: 0.58);
    final fullPath = Path()..addRect(Offset.zero & size);
    if (highlightRect == null) {
      canvas.drawPath(fullPath, overlay);
      return;
    }

    final holePath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          highlightRect!.inflate(12),
          const Radius.circular(16),
        ),
      );
    final path = Path.combine(PathOperation.difference, fullPath, holePath);
    canvas.drawPath(path, overlay);
  }

  @override
  bool shouldRepaint(covariant _TourScrimPainter oldDelegate) {
    return oldDelegate.highlightRect != highlightRect;
  }
}
