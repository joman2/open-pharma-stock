// SPDX-License-Identifier: GPL-3.0-or-later
//
// Movimento partilhado pela app: gavetas que deslizam com suavidade,
// botões que respondem ao toque, números que mudam com animação e
// destaque breve no que acabou de mudar. Respeita "reduzir animações".
import 'package:flutter/material.dart';

/// Ritmo das gavetas (bottom sheets).
const AnimationStyle appSheetMotion = AnimationStyle(
  duration: Duration(milliseconds: 340),
  reverseDuration: Duration(milliseconds: 220),
  curve: Curves.easeOutCubic,
  reverseCurve: Curves.easeInCubic,
);

/// [showModalBottomSheet] com a pega visível, arrasto suave e o ritmo da app.
Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  bool isScrollControlled = false,
  bool isDismissible = true,
  bool useSafeArea = false,
  bool? showDragHandle = true,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    backgroundColor: backgroundColor,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    useSafeArea: useSafeArea,
    showDragHandle: showDragHandle,
    enableDrag: enableDrag,
    sheetAnimationStyle: appSheetMotion,
  );
}

bool _reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Encolhe ligeiramente enquanto se carrega (como um botão físico).
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = 0.96});

  final Widget child;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down && !_reduceMotion(context) ? widget.scale : 1,
        duration: Duration(milliseconds: _down ? 70 : 160),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// Texto que troca com um pequeno salto quando o valor muda.
class AnimatedCount extends StatelessWidget {
  const AnimatedCount(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: _reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: 0.7, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      child: Text(text, key: ValueKey(text), style: style),
    );
  }
}

/// Fundo que acende e se apaga quando o conteúdo acaba de mudar
/// (ex.: produto que recebeu mais uma embalagem). Mude a [key] para
/// voltar a acender.
class FreshHighlight extends StatelessWidget {
  const FreshHighlight({
    super.key,
    required this.active,
    required this.child,
    this.color = const Color(0xFF5CE1A8),
    this.borderRadius = const BorderRadius.all(Radius.circular(18)),
  });

  final bool active;
  final Widget child;
  final Color color;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    if (!active || _reduceMotion(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: const Duration(milliseconds: 1400),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          border: Border.all(color: color.withValues(alpha: 0.9 * t), width: 2),
          color: color.withValues(alpha: 0.10 * t),
        ),
        child: Transform.scale(scale: 1 + 0.02 * t, child: child),
      ),
    );
  }
}

/// Entrada suave (sobe e aparece) para blocos que surgem no ecrã.
class SlideFadeSwitcher extends StatelessWidget {
  const SlideFadeSwitcher({
    super.key,
    required this.child,
    this.offset = const Offset(0, 0.06),
    this.duration = const Duration(milliseconds: 280),
  });

  final Widget child;
  final Offset offset;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: _reduceMotion(context) ? Duration.zero : duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(begin: offset, end: Offset.zero).animate(animation),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
