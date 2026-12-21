import 'package:animations/animations.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'app_ui.dart';

/// A number that counts to its new value. Builds a single [Text] whose final
/// string is exactly [formatMetric], so it is searchable and readable.
class CountingNumber extends StatelessWidget {
  const CountingNumber(
    this.value, {
    super.key,
    required this.digits,
    this.style,
    this.prefix = '',
    this.suffix = '',
    this.duration = AppMotion.count,
    this.fromZero = false,
  });

  final double value;
  final int digits;
  final TextStyle? style;
  final String prefix;
  final String suffix;
  final Duration duration;
  final bool fromZero;

  String _text(double v) => '$prefix${formatMetric(v, digits)}$suffix';

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: fromZero ? 0 : value, end: value),
      duration: AppMotion.of(context, duration),
      curve: AppMotion.enter,
      builder: (_, v, _) => Text(
        _text(v),
        semanticsLabel: _text(value),
        maxLines: 1,
        softWrap: false,
        style: style,
      ),
    );
  }
}

/// Slides and fades content in once. Stagger siblings with [index].
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  static const _stagger = 55;
  late final int _delay = widget.index.clamp(0, 8) * _stagger;
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _delay + AppMotion.slow.inMilliseconds),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Interval(
      _delay / (_delay + AppMotion.slow.inMilliseconds),
      1,
      curve: AppMotion.enter,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _controller.value = 1;
    } else if (_controller.isDismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      builder: (_, child) => Opacity(
        opacity: _curve.value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, 22 * (1 - _curve.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Subtle press feedback for large surfaces.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.scale = 0.975});

  final Widget child;
  final double scale;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool value) {
    if (_down != value && mounted) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down && !AppMotion.reduced(context) ? widget.scale : 1,
        duration: AppMotion.quick,
        curve: AppMotion.move,
        child: widget.child,
      ),
    );
  }
}

/// Grows a tile or button into its page. [onClosed] receives the page's
/// Navigator result, exactly like awaiting Navigator.push.
class MorphOpen<T extends Object?> extends StatelessWidget {
  const MorphOpen({
    super.key,
    required this.closedBuilder,
    required this.openBuilder,
    this.onClosed,
    this.closedRadius = AppRadii.large,
    this.closedColor = Colors.transparent,
    this.closedShape,
    this.openColor,
  });

  final Widget Function(BuildContext context, VoidCallback open) closedBuilder;
  final WidgetBuilder openBuilder;
  final void Function(T? result)? onClosed;
  final double closedRadius;
  final Color closedColor;
  final ShapeBorder? closedShape;
  final Color? openColor;

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).scaffoldBackgroundColor;
    return OpenContainer<T>(
      tappable: false,
      transitionType: ContainerTransitionType.fadeThrough,
      transitionDuration: AppMotion.of(
        context,
        const Duration(milliseconds: 460),
      ),
      closedElevation: 0,
      openElevation: 0,
      closedColor: closedColor,
      middleColor: background,
      openColor: openColor ?? background,
      closedShape:
          closedShape ??
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(closedRadius),
          ),
      onClosed: onClosed,
      closedBuilder: closedBuilder,
      openBuilder: (context, _) => openBuilder(context),
    );
  }
}

/// Forward/back movement for secondary pages such as settings details.
Route<T> sharedAxisRoute<T>(
  WidgetBuilder builder, {
  SharedAxisTransitionType type = SharedAxisTransitionType.horizontal,
}) {
  return PageRouteBuilder<T>(
    transitionDuration: AppMotion.base,
    reverseTransitionDuration: AppMotion.base,
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, animation, secondary, child) {
      if (AppMotion.reduced(context)) return child;
      return SharedAxisTransition(
        animation: animation,
        secondaryAnimation: secondary,
        transitionType: type,
        fillColor: Theme.of(context).scaffoldBackgroundColor,
        child: child,
      );
    },
  );
}

/// Eases the height of a changing section. Without animations it is left out
/// entirely: AnimatedSize fails its own layout with a duration of zero.
class SmoothHeight extends StatelessWidget {
  const SmoothHeight({
    super.key,
    this.alignment = Alignment.topCenter,
    required this.child,
  });
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppMotion.reduced(context)
      ? child
      : AnimatedSize(
          duration: AppMotion.base,
          curve: AppMotion.move,
          alignment: alignment,
          child: child,
        );
}
