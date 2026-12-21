import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_theme.dart';

/// Lets a parent rock the fuel, e.g. on a tab change or a scroll fling.
class LiquidController extends ChangeNotifier {
  double _impulse = 0;

  /// Positive values push the surface to the right. 1 is a firm nudge.
  void nudge(double strength) {
    _impulse = strength;
    notifyListeners();
  }
}

/// A tank of diesel. The surface follows a small spring simulation: a new
/// [level], a horizontal drag or a [LiquidController.nudge] set it in motion,
/// then it comes to rest and the ticker stops. It never runs idle.
///
/// [child] is painted once. Wherever the fuel covers it, its pixels take on
/// [onFuel], so numerals flip colour exactly along the moving surface. The
/// child therefore must not contain compositing layers (Opacity, repaint
/// boundaries, platform views). Animate it by rebuilding instead.
class LiquidTank extends StatefulWidget {
  const LiquidTank({
    super.key,
    required this.level,
    this.child,
    this.controller,
    this.borderRadius = BorderRadius.zero,
    this.color,
    this.surfaceColor = AppColors.fuelSurface,
    this.topColor = AppColors.fuelTop,
    this.bottomColor = AppColors.fuelBottom,
    this.onFuel = AppColors.onFuel,
    this.waveHeight = 9,
    this.fillFromEmpty = true,
  });

  /// 0 is empty, 1 is full.
  final double level;
  final Widget? child;
  final LiquidController? controller;
  final BorderRadius borderRadius;

  /// Empty part of the tank. Defaults to the theme's container colour.
  final Color? color;
  final Color surfaceColor;
  final Color topColor;
  final Color bottomColor;
  final Color onFuel;

  /// Largest wave in logical pixels. Small gauges want 2 to 4.
  final double waveHeight;

  /// Pour in on first build instead of starting at [level].
  final bool fillFromEmpty;

  @override
  State<LiquidTank> createState() => _LiquidTankState();
}

class _LiquidTankState extends State<LiquidTank>
    with SingleTickerProviderStateMixin {
  final _motion = _LiquidMotion();
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  bool _reduced = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    widget.controller?.addListener(_nudged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = AppMotion.reduced(context);
    if (!_started) {
      _started = true;
      if (_reduced || !widget.fillFromEmpty) {
        _motion.settle(widget.level);
      } else {
        _motion.level = 0;
        _pour(energy: 1);
      }
    } else if (_reduced) {
      _ticker.stop();
      _motion.settle(widget.level);
    }
  }

  @override
  void didUpdateWidget(LiquidTank oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_nudged);
      widget.controller?.addListener(_nudged);
    }
    if (oldWidget.level != widget.level) {
      final change = (widget.level - oldWidget.level).abs();
      _pour(energy: (0.35 + change * 1.6).clamp(0, 1));
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_nudged);
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  void _nudged() => _push(widget.controller!._impulse);

  void _pour({required double energy}) {
    if (_reduced) return _motion.settle(widget.level);
    _motion.energy = math.max(_motion.energy, energy);
    _run();
  }

  void _push(double strength) {
    if (_reduced) return;
    _motion
      ..tiltVelocity += strength.clamp(-1.6, 1.6) * 1.5
      ..energy = math.max(_motion.energy, strength.abs().clamp(0, 1) * 0.8);
    _run();
  }

  void _run() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (_motion.advance(dt, widget.level.clamp(0, 1))) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: (event) {
        final dx = event.delta.dx;
        if (dx.abs() > event.delta.dy.abs()) _push(dx / 90);
      },
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        child: RepaintBoundary(
          child: _LiquidBox(
            motion: _motion,
            color:
                widget.color ??
                Theme.of(context).colorScheme.surfaceContainerHigh,
            surfaceColor: widget.surfaceColor,
            topColor: widget.topColor,
            bottomColor: widget.bottomColor,
            onFuel: widget.onFuel,
            waveHeight: widget.waveHeight,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _LiquidMotion extends ChangeNotifier {
  double level = 0;
  double levelVelocity = 0;
  double tilt = 0;
  double tiltVelocity = 0;
  double energy = 0;
  double phase = 0;

  void settle(double target) {
    level = target.clamp(0, 1);
    levelVelocity = tilt = tiltVelocity = energy = 0;
    notifyListeners();
  }

  /// Fixed substeps keep the springs stable after a dropped frame.
  bool advance(double dt, double target) {
    var rest = dt.clamp(0.0, 0.1);
    while (rest > 0) {
      final step = math.min(rest, 1 / 120);
      rest -= step;
      levelVelocity += ((target - level) * 34 - levelVelocity * 9.2) * step;
      level += levelVelocity * step;
      tiltVelocity += (-tilt * 58 - tiltVelocity * 3.4) * step;
      tilt += tiltVelocity * step;
      energy *= math.exp(-1.55 * step);
      phase += step * (2.4 + energy * 3.2);
    }
    final still =
        (target - level).abs() < 0.0006 &&
        levelVelocity.abs() < 0.002 &&
        tilt.abs() < 0.0015 &&
        tiltVelocity.abs() < 0.008 &&
        energy < 0.012;
    if (still) {
      level = target;
      levelVelocity = tilt = tiltVelocity = energy = 0;
    }
    notifyListeners();
    return still;
  }
}

class _LiquidBox extends SingleChildRenderObjectWidget {
  const _LiquidBox({
    required this.motion,
    required this.color,
    required this.surfaceColor,
    required this.topColor,
    required this.bottomColor,
    required this.onFuel,
    required this.waveHeight,
    super.child,
  });

  final _LiquidMotion motion;
  final Color color;
  final Color surfaceColor;
  final Color topColor;
  final Color bottomColor;
  final Color onFuel;
  final double waveHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLiquid(motion, this);

  @override
  void updateRenderObject(BuildContext context, _RenderLiquid renderObject) =>
      renderObject.style = this;
}

class _RenderLiquid extends RenderProxyBox {
  _RenderLiquid(this.motion, this._style);

  final _LiquidMotion motion;
  _LiquidBox _style;
  set style(_LiquidBox value) {
    _style = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    motion.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    motion.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  Size computeSizeForNoChild(BoxConstraints constraints) => constraints.biggest;

  double _surface(double x, {required bool back}) {
    final width = size.width;
    final base = size.height * (1 - motion.level);
    final slope = (x / width - 0.5) * motion.tilt * math.min(width, 260) * 0.5;
    // A faint swell remains at rest, so the surface still reads as liquid.
    final amplitude = _style.waveHeight * (0.2 + motion.energy);
    final t = motion.phase + (back ? 1.9 : 0);
    final k = 2 * math.pi / math.max(width, 1);
    return base +
        slope * (back ? -0.55 : 1) +
        math.sin(x * k * 1.15 + t * 2.1) * amplitude * 0.62 +
        math.sin(x * k * 2.3 - t * 2.9) * amplitude * 0.38;
  }

  Path _line({required bool back}) {
    final path = Path()..moveTo(0, _surface(0, back: back));
    const step = 6.0;
    for (var x = step; x < size.width + step; x += step) {
      path.lineTo(math.min(x, size.width), _surface(x, back: back));
    }
    return path;
  }

  Path _body({required bool back}) {
    return _line(back: back)
      ..lineTo(size.width, size.height + 1)
      ..lineTo(0, size.height + 1)
      ..close();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final bounds = Offset.zero & size;
    canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..drawRect(bounds, Paint()..color = _style.color);

    final visible = motion.level > 0.001;
    final front = visible ? _body(back: false) : Path();
    if (visible) {
      final top = size.height * (1 - motion.level);
      canvas.drawPath(
        _body(back: true),
        Paint()..color = _style.bottomColor.withValues(alpha: 0.42),
      );
      canvas.drawPath(
        front,
        Paint()
          ..shader =
              LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_style.topColor, _style.bottomColor],
              ).createShader(
                Rect.fromLTRB(
                  0,
                  top,
                  size.width,
                  math.max(size.height, top + 1),
                ),
              ),
      );
      // A lit meniscus, kept inside the body so the edge stays crisp.
      canvas
        ..save()
        ..clipPath(front)
        ..drawPath(
          _line(back: false),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.min(5, _style.waveHeight)
            ..color = _style.surfaceColor,
        )
        ..restore();
    }
    canvas.restore();

    if (child == null) return;
    if (!visible) return super.paint(context, offset);
    canvas.saveLayer(offset & size, Paint());
    super.paint(context, offset);
    assert(
      identical(canvas, context.canvas),
      'LiquidTank.child must not contain compositing layers.',
    );
    canvas
      ..drawPath(
        front.shift(offset),
        Paint()
          ..color = _style.onFuel
          ..blendMode = BlendMode.srcATop,
      )
      ..restore();
  }
}
