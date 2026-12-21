import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/fuel_log.dart';
import '../models/fuel_log_statistics.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import 'pill_switch.dart';
import 'app_ui.dart';

/// All charts use the same definitions. Callers pass only validated logs.
/// A price is effective cost divided by volume, even for an old receipt
/// where the unit price was not recorded.
enum DrivingMetric {
  consumption('Verbrauch', 'L/100 km', Icons.speed_rounded, 1),
  price('Literpreis', '€/L', Icons.local_gas_station_outlined, 3),
  cost('Kosten je 100 km', '€/100 km', Icons.payments_outlined, 2);

  const DrivingMetric(this.label, this.unit, this.icon, this.digits);

  final String label;
  final String unit;
  final IconData icon;
  final int digits;

  double average(FuelLogStatistics stats) => switch (this) {
    consumption => stats.averageConsumption,
    price => stats.averagePricePerLiter,
    cost => stats.totalKm > 0 ? stats.totalCosts / stats.totalKm * 100 : 0,
  };

  double reading(FuelLog log) => switch (this) {
    consumption => log.consumptionCalculated!,
    price => log.costs / log.liters,
    cost => log.costs / log.tripKm * 100,
  };

  Color accent(ColorScheme scheme) =>
      this == consumption ? scheme.primary : scheme.secondary;
}

/// Segmented switch with one gliding indicator. All segments share the width
/// of the longest label; if that does not fit, the switch scrolls.
class MetricSwitch extends StatelessWidget {
  const MetricSwitch({
    super.key,
    required this.metric,
    required this.onChanged,
  });

  final DrivingMetric metric;
  final ValueChanged<DrivingMetric> onChanged;

  @override
  Widget build(BuildContext context) => PillSwitch(
    values: DrivingMetric.values,
    value: metric,
    label: (metric) => metric == DrivingMetric.cost ? 'Kosten' : metric.label,
    semanticLabel: (metric) => metric.label,
    onChanged: onChanged,
  );
}

Size _measure(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}

/// The readings of single stops on a true time axis. Drag or tap to read a
/// stop; [onScrub] receives it, and null once the reading is released.
///
/// [height] is the plot itself. The row with the dates sits below it and
/// grows with the text size. The dashed line is the weighted average of
/// exactly the given [logs].
///
/// Beyond 48 stops the single readings turn into noise. They step
/// back and a second, stronger curve shows the weighted average of the
/// neighbouring stops.
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.logs,
    required this.metric,
    this.height = 180,
    this.showAverage = true,
    this.onScrub,
  });

  /// Oldest first, every entry valid for statistics.
  final List<FuelLog> logs;
  final DrivingMetric metric;
  final double height;
  final bool showAverage;
  final ValueChanged<FuelLog?>? onScrub;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  static const _denseAt = 48;
  static const _neighbours = 4;

  int? _active;
  late _Timeline _timeline = _Timeline(widget.logs);

  @override
  void didUpdateWidget(TrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final timeline = _Timeline(widget.logs);
    if (timeline.signature != _timeline.signature) {
      if (_active != null) {
        _active = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onScrub?.call(null);
        });
      }
    }
    _timeline = timeline;
  }

  void _scrub(int? index) {
    if (index == _active) return;
    if (index != null) HapticFeedback.selectionClick();
    setState(() => _active = index);
    widget.onScrub?.call(index == null ? null : widget.logs[index]);
  }

  String _spoken(int index) {
    final log = widget.logs[index];
    return '${formatAppDate(log.date)}: ${_value(widget.metric.reading(log))}';
  }

  String _value(double value) =>
      '${formatMetric(value, widget.metric.readingDigits)} ${widget.metric.unit}';

  @override
  Widget build(BuildContext context) {
    final logs = widget.logs;
    final metric = widget.metric;
    if (logs.isEmpty) return SizedBox(height: widget.height);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final axisStyle = theme.textTheme.labelSmall!.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w500,
      letterSpacing: 0,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final values = [for (final log in logs) metric.reading(log)];
    final average = metric.average(FuelLogStatistics.fromLogs(logs));
    final scale = _ValueScale(values, metric);
    final averageText = 'Ø ${formatMetric(average, metric.axisDigits)}';
    final averageStyle = axisStyle.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w700,
    );
    var axisWidth = widget.showAverage
        ? _measure(averageText, averageStyle, scaler).width
        : 0.0;
    for (final tick in scale.ticks) {
      axisWidth = math.max(
        axisWidth,
        _measure(formatMetric(tick, scale.digits), axisStyle, scaler).width,
      );
    }
    axisWidth += AppSpacing.xs;
    final dateHeight = scaler.scale(axisStyle.fontSize!) * 1.4 + AppSpacing.xs;
    final last = logs.length - 1;
    final active = _active;

    return Semantics(
      container: true,
      label:
          '${metric.label} im Verlauf, ${logs.length} Tankstopps. '
          'Durchschnitt ${_value(average)}, '
          'niedrigster Wert ${_value(values.reduce(math.min))}, '
          'höchster Wert ${_value(values.reduce(math.max))}.',
      value: _spoken(active ?? last),
      increasedValue: _spoken(math.min((active ?? last) + 1, last)),
      decreasedValue: _spoken(math.max((active ?? last) - 1, 0)),
      onIncrease: () => _scrub(math.min((active ?? last) + 1, last)),
      onDecrease: () => _scrub(math.max((active ?? last) - 1, 0)),
      excludeSemantics: true,
      child: _captioned(
        logs.length > _denseAt,
        style: axisStyle,
        indent: axisWidth,
        child: SizedBox(
          height: widget.height + dateHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final plot = Rect.fromLTRB(
                axisWidth,
                0,
                constraints.maxWidth,
                widget.height,
              );
              final frame = _Frame(plot, _timeline, scale);
              int nearest(Offset position) => frame.nearest(position.dx);
              return TapRegion(
                onTapOutside: (_) => _scrub(null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final index = nearest(details.localPosition);
                    _scrub(index == _active ? null : index);
                  },
                  onHorizontalDragStart: (d) =>
                      _scrub(nearest(d.localPosition)),
                  onHorizontalDragUpdate: (d) =>
                      _scrub(nearest(d.localPosition)),
                  onHorizontalDragEnd: (_) => _scrub(null),
                  onHorizontalDragCancel: () {},
                  onLongPressStart: (d) => _scrub(nearest(d.localPosition)),
                  onLongPressMoveUpdate: (d) =>
                      _scrub(nearest(d.localPosition)),
                  onLongPressEnd: (_) => _scrub(null),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _AxisPainter(
                            frame: frame,
                            style: axisStyle,
                            averageStyle: averageStyle,
                            average: widget.showAverage ? average : null,
                            averageText: averageText,
                            background: theme.scaffoldBackgroundColor,
                            scaler: scaler,
                          ),
                        ),
                      ),
                      Positioned.fromRect(
                        rect: plot,
                        child: AnimatedSwitcher(
                          duration: AppMotion.of(context, AppMotion.base),
                          child: _DrawIn(
                            // Another set of stops is another curve. Only a
                            // change of metric morphs the existing one.
                            key: ValueKey(_timeline.signature),
                            child: _curves(
                              frame,
                              values,
                              widget.showAverage ? average : null,
                            ),
                          ),
                        ),
                      ),
                      if (active != null && active < logs.length)
                        ..._reading(context, frame, values, active),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _captioned(
    bool dense, {
    required TextStyle style,
    required double indent,
    required Widget child,
  }) {
    if (!dense) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        Padding(
          padding: EdgeInsets.only(left: indent, top: AppSpacing.xs),
          child: Text(
            'Kräftige Linie: Schnitt aus je ${2 * _neighbours + 1} Tankstopps',
            style: style,
          ),
        ),
      ],
    );
  }

  Widget _curves(_Frame frame, List<double> values, double? average) {
    final readings = _line(frame, values, average);
    if (values.length <= _denseAt) return readings;
    return Stack(fit: StackFit.expand, children: [readings, _trend(frame)]);
  }

  Widget _trend(_Frame frame) {
    final logs = widget.logs;
    return LineChart(
      LineChartData(
        minX: frame.minX,
        maxX: frame.maxX,
        minY: frame.scale.min,
        maxY: frame.scale.max,
        gridData: const FlGridData(show: false),
        titlesData: const FlTitlesData(show: false),
        borderData: FlBorderData(show: false),
        lineTouchData: const LineTouchData(enabled: false),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (var i = 0; i < logs.length; i++)
                FlSpot(
                  _timeline.x[i],
                  widget.metric.average(
                    FuelLogStatistics.fromLogs(
                      logs.sublist(
                        math.max(0, i - _neighbours),
                        math.min(logs.length, i + _neighbours + 1),
                      ),
                    ),
                  ),
                ),
            ],
            color: widget.metric.accent(Theme.of(context).colorScheme),
            barWidth: 3,
            isStrokeCapRound: true,
            isStrokeJoinRound: true,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
      duration: AppMotion.of(context, AppMotion.slow),
      curve: AppMotion.move,
    );
  }

  Widget _line(_Frame frame, List<double> values, double? average) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.metric.accent(scheme);
    final surface = Theme.of(context).scaffoldBackgroundColor;
    final last = values.length - 1;
    // Hundreds of stops need a finer pen than ten.
    final spacing = frame.plot.width / math.max(1, last);
    final dots = spacing > 22;
    final dense = values.length > _denseAt;
    return LineChart(
      LineChartData(
        minX: frame.minX,
        maxX: frame.maxX,
        minY: frame.scale.min,
        maxY: frame.scale.max,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: frame.scale.interval,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: scheme.outlineVariant, strokeWidth: 1),
        ),
        titlesData: const FlTitlesData(show: false),
        borderData: FlBorderData(show: false),
        extraLinesData: ExtraLinesData(
          extraLinesOnTop: false,
          horizontalLines: [
            if (average != null)
              HorizontalLine(
                y: average,
                color: scheme.onSurfaceVariant,
                strokeWidth: 1.5,
                dashArray: const [6, 4],
              ),
          ],
        ),
        lineTouchData: const LineTouchData(enabled: false),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (final (index, value) in values.indexed)
                FlSpot(_timeline.x[index], value),
            ],
            color: dense ? color.withValues(alpha: 0.42) : color,
            barWidth: dense ? 1.2 : (spacing > 7 ? 2.5 : 2),
            isCurved: true,
            curveSmoothness: 0.24,
            preventCurveOverShooting: true,
            preventCurveOvershootingThreshold: 0,
            isStrokeCapRound: true,
            isStrokeJoinRound: true,
            dotData: FlDotData(
              checkToShowDot: (spot, _) => dots || spot.x == _timeline.x.last,
              getDotPainter: (_, _, _, index) => index == last
                  ? FlDotCirclePainter(
                      radius: 5.5,
                      color: color,
                      strokeWidth: 3,
                      strokeColor: surface,
                    )
                  : FlDotCirclePainter(
                      radius: 2.5,
                      color: color,
                      strokeWidth: 1.5,
                      strokeColor: surface,
                    ),
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  color.withValues(alpha: dense ? 0.14 : 0.26),
                  color.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
      ),
      duration: AppMotion.of(context, AppMotion.slow),
      curve: AppMotion.move,
    );
  }

  List<Widget> _reading(
    BuildContext context,
    _Frame frame,
    List<double> values,
    int index,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final x = frame.x(index);
    final y = frame.y(values[index]);
    final onRight = x < frame.plot.center.dx;
    const gap = 14.0;
    return [
      Positioned(
        left: x - 0.75,
        top: 0,
        width: 1.5,
        height: frame.plot.height,
        child: ColoredBox(color: scheme.onSurface.withValues(alpha: 0.55)),
      ),
      Positioned(
        left: x - 8,
        top: y - 8,
        width: 16,
        height: 16,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.onSurface,
            border: Border.all(color: theme.scaffoldBackgroundColor, width: 3),
          ),
        ),
      ),
      Positioned(
        left: onRight ? x + gap : null,
        right: onRight ? null : frame.plot.right - x + gap,
        // Beside the cursor, so it never covers the point itself.
        top: 0,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.max(40, frame.plot.width / 2 - gap),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadii.small),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _value(values[index]),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      formatAppDate(widget.logs[index].date),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }
}

extension DrivingMetricReading on DrivingMetric {
  /// A single stop deserves one more digit than a rounded average.
  int get readingDigits => math.max(2, digits);
  int get axisDigits => this == DrivingMetric.price ? 2 : 1;
}

/// Wipes the curve in from the left once.
class _DrawIn extends StatelessWidget {
  const _DrawIn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: AppMotion.reduced(context) ? 1 : 0, end: 1),
      duration: AppMotion.of(context, AppMotion.count),
      curve: AppMotion.move,
      builder: (_, progress, child) =>
          ClipRect(clipper: _WipeClipper(progress), child: child),
      child: child,
    );
  }
}

class _WipeClipper extends CustomClipper<Rect> {
  const _WipeClipper(this.progress);

  final double progress;

  // The last dot may stand out of the plot on every side.
  static const _bleed = 12.0;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    -_bleed,
    -_bleed,
    -_bleed + (size.width + 2 * _bleed) * progress,
    size.height + _bleed,
  );

  @override
  bool shouldReclip(_WipeClipper oldClipper) => oldClipper.progress != progress;
}

/// Days since the first stop. Stops on the same day keep their order, a hair
/// apart, so every reading stays a separate point.
class _Timeline {
  _Timeline(List<FuelLog> logs)
    : dates = [for (final log in logs) _day(log.date)] {
    for (final date in dates) {
      final days = date.difference(dates.first).inHours / 24;
      x.add(x.isEmpty ? 0 : math.max(days, x.last + 0.2));
    }
    signature = (
      logs.length,
      logs.firstOrNull?.id,
      logs.firstOrNull?.date,
      logs.lastOrNull?.id,
      logs.lastOrNull?.date,
    );
  }

  final List<DateTime> dates;
  final x = <double>[];
  late final Object signature;

  static DateTime _day(String raw) {
    final date = tryParseAppDate(raw)!;
    return DateTime.utc(date.year, date.month, date.day);
  }
}

/// Clean steps around the readings. A line may start above zero; bars never.
class _ValueScale {
  _ValueScale(List<double> values, DrivingMetric metric) {
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final span = math.max(
      high - low,
      metric == DrivingMetric.price ? 0.06 : 0.8,
    );
    final rough = span / 2.4;
    final power = math.pow(10, (math.log(rough) / math.ln10).floor());
    final step = [1, 2, 5, 10].firstWhere((s) => s * power >= rough);
    interval = (step * power).toDouble();
    min = math.max(0, low - span * 0.12);
    max = high + span * 0.12;
    digits = interval >= 1 ? 0 : (interval >= 0.1 ? 1 : 2);
    for (
      var tick = (min / interval).ceil();
      tick * interval <= max + interval * 1e-6;
      tick++
    ) {
      ticks.add(tick * interval);
    }
  }

  late final double min;
  late final double max;
  late final double interval;
  late final int digits;
  final ticks = <double>[];
}

/// One mapping from data to pixels for the curve, its axes and the cursor.
class _Frame {
  _Frame(this.plot, this.timeline, this.scale) {
    final span = timeline.x.last;
    // Room for the emphasised dots inside the plot.
    const left = 3.0;
    const right = 9.0;
    final inner = math.max(1.0, plot.width - left - right);
    if (span == 0) {
      minX = -1;
      maxX = 1;
    } else {
      minX = -span * left / inner;
      maxX = span + span * right / inner;
    }
  }

  final Rect plot;
  final _Timeline timeline;
  final _ValueScale scale;
  late final double minX;
  late final double maxX;

  double _x(double days) =>
      plot.left + (days - minX) / (maxX - minX) * plot.width;
  double x(int index) => _x(timeline.x[index]);
  double xAt(DateTime date) =>
      _x(date.difference(timeline.dates.first).inHours / 24);
  double y(double value) =>
      plot.bottom - (value - scale.min) / (scale.max - scale.min) * plot.height;

  int nearest(double dx) {
    var best = 0;
    for (var i = 1; i < timeline.x.length; i++) {
      if ((x(i) - dx).abs() <= (x(best) - dx).abs()) best = i;
    }
    return best;
  }
}

class _AxisPainter extends CustomPainter {
  const _AxisPainter({
    required this.frame,
    required this.style,
    required this.averageStyle,
    required this.average,
    required this.averageText,
    required this.background,
    required this.scaler,
  });

  final _Frame frame;
  final TextStyle style;
  final TextStyle averageStyle;
  final double? average;
  final String averageText;
  final Color background;
  final TextScaler scaler;

  TextPainter _text(String text, TextStyle style) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final plot = frame.plot;
    final taken = <Rect>[];
    void valueLabel(String text, double value, TextStyle style) {
      final painter = _text(text, style);
      final top = (frame.y(value) - painter.height / 2)
          .clamp(0.0, math.max(0.0, plot.bottom - painter.height))
          .toDouble();
      final box = Rect.fromLTWH(0, top, painter.width, painter.height);
      if (!taken.any((other) => other.overlaps(box))) {
        painter.paint(canvas, box.topLeft);
        taken.add(box);
      }
      painter.dispose();
    }

    if (average case final value?) valueLabel(averageText, value, averageStyle);
    for (final tick in frame.scale.ticks) {
      valueLabel(formatMetric(tick, frame.scale.digits), tick, style);
    }

    // Dates: whole years, then quarters or months, then the two ends.
    final dates = frame.timeline.dates;
    final days = dates.last.difference(dates.first).inDays;
    final ticks = <(double, String)>[];
    if (days > 550) {
      for (var y = dates.first.year; y <= dates.last.year; y++) {
        final start = DateTime.utc(y);
        if (!start.isBefore(dates.first)) ticks.add((frame.xAt(start), '$y'));
      }
    } else if (days > 75) {
      final step = days > 200 ? 3 : (days > 120 ? 2 : 1);
      var month = DateTime.utc(
        dates.first.year,
        dates.first.month + (dates.first.day > 15 ? 1 : 0),
      );
      while (!month.isAfter(dates.last)) {
        if ((month.month - 1) % step == 0) {
          ticks.add((
            frame.xAt(month),
            month.month == 1 ? '${month.year}' : _months[month.month - 1],
          ));
        }
        month = DateTime.utc(month.year, month.month + 1);
      }
    }
    if (ticks.length < 2) {
      String label(DateTime d) => '${d.day}. ${_months[d.month - 1]}';
      ticks
        ..clear()
        ..add((frame.xAt(dates.first), label(dates.first)));
      if (days > 0) ticks.add((frame.xAt(dates.last), label(dates.last)));
    }
    var free = double.negativeInfinity;
    for (final (x, text) in ticks) {
      final painter = _text(text, style);
      final left = (x - painter.width / 2)
          .clamp(plot.left, math.max(plot.left, plot.right - painter.width))
          .toDouble();
      if (left >= free) {
        painter.paint(canvas, Offset(left, size.height - painter.height));
        free = left + painter.width + AppSpacing.xs;
      }
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(_AxisPainter old) =>
      old.frame != frame || old.style != style || old.average != average;
}

const _months = [
  'Jan',
  'Feb',
  'Mär',
  'Apr',
  'Mai',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Okt',
  'Nov',
  'Dez',
];
