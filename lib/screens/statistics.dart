import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/fuel_log.dart';
import '../models/fuel_log_statistics.dart';
import '../models/logbook.dart';
import '../models/logbook_insights.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/liquid.dart';
import '../widgets/motion.dart';
import '../widgets/stat_card.dart';
import 'berechnungsgrundlagen_screen.dart';
import 'entry_detail.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({
    super.key,
    required this.book,
    required this.onRefresh,
    this.repository,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;
  final FuelLogRepository? repository;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  final _scroll = ScrollController();
  StatsPeriod _period = StatsPeriod.recent;
  DrivingMetric _metric = DrivingMetric.consumption;
  LogbookInsights? _insights;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(StatisticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book != widget.book) _read();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _read() {
    final insights = widget.book.validLogs.isEmpty
        ? null
        : LogbookInsights(widget.book);
    _insights = insights;
    // The last stop of a year may just have been deleted.
    if (insights != null && !insights.periods.contains(_period)) {
      _period = StatsPeriod.recent;
    }
  }

  void _choose(StatsPeriod period, {bool toTop = false}) {
    if (period != _period) {
      HapticFeedback.selectionClick();
      setState(() => _period = period);
    }
    if (!toTop || !_scroll.hasClients) return;
    if (AppMotion.reduced(context)) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: AppMotion.slow, curve: AppMotion.move);
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final insights = _insights;
    return LogbookPage(
      controller: _scroll,
      onRefresh: widget.onRefresh,
      header: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'Statistik',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Berechnungsgrundlagen',
            onPressed: () => Navigator.push<void>(
              context,
              sharedAxisRoute(
                (_) => BerechnungsgrundlagenScreen(stats: book.stats),
              ),
            ),
            icon: const Icon(Icons.calculate_outlined),
          ),
        ],
      ),
      controls: insights == null
          ? null
          : _PeriodPicker(
              periods: insights.periods,
              selected: _period,
              onChanged: _choose,
            ),
      children: [
        if (book.isLoading)
          const LinearProgressIndicator()
        else if (book.hasError)
          const LogbookError()
        else if (book.logs.isEmpty)
          const AppEmptyState(
            icon: Icons.insights_rounded,
            title: 'Noch keine Tankstopps',
            message:
                'Nach dem ersten Tankstopp siehst du hier Verbrauch und Kosten.',
          )
        else if (insights == null)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.lg),
            child: StatusBanner(
              title: 'Noch keine Auswertung',
              message: 'Ergänze die fehlenden Werte im Verlauf.',
            ),
          )
        else
          ..._story(insights.of(_period), insights),
      ],
    );
  }

  List<Widget> _story(PeriodInsights data, LogbookInsights insights) {
    final ignored = widget.book.stats.ignoredLogCount;
    const gap = SizedBox(height: AppSpacing.xxl);
    return [
      _Headline(
        data: data,
        metric: _metric,
        onMetric: (metric) => setState(() => _metric = metric),
      ),
      gap,
      Reveal(
        index: 1,
        child: _Spending(data: data, metric: _metric),
      ),
      gap,
      Reveal(index: 2, child: _Totals(stats: data.stats)),
      if (widget.book.years.length > 1) ...[
        gap,
        Reveal(
          child: _Years(
            years: widget.book.years,
            metric: _metric,
            overall: _metric.average(widget.book.stats),
            selected: _period.year,
            onSelected: (year) => _choose(StatsPeriod.year(year), toTop: true),
          ),
        ),
      ],
      if (data.computer case final computer?) ...[
        gap,
        Reveal(child: _TripComputer(deviation: computer)),
      ],
      if (data.logs.length > 2) ...[
        gap,
        Reveal(
          child: _Records(
            records: data.records,
            open: (log, child) => _EntryMorph(
              log: log,
              book: widget.book,
              repository: widget.repository,
              onSaved: widget.onRefresh,
              child: child,
            ),
          ),
        ),
      ],
      if (ignored > 0) ...[
        const SizedBox(height: AppSpacing.xl),
        Text(
          ignored == 1
              ? 'Ein unvollständiger Tankstopp ist nur im Verlauf sichtbar.'
              : '$ignored unvollständige Tankstopps sind nur im Verlauf sichtbar.',
          style: _quiet(context),
        ),
      ],
    ];
  }
}

TextStyle? _quiet(BuildContext context) => Theme.of(context)
    .textTheme
    .bodyMedium
    ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

/// Gauge numerals are large already. They grow a little with the system's
/// text size, but never push everything else off the screen.
class _Figure extends StatelessWidget {
  const _Figure({
    required this.value,
    required this.digits,
    required this.unit,
    required this.size,
    this.duration = AppMotion.count,
  });

  final double value;
  final int digits;
  final String unit;
  final double size;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final unitStyle = size > 60
        ? theme.textTheme.titleLarge
        : (size > 30 ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: size > 60 ? 1.15 : 1.5,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            CountingNumber(
              value,
              digits: digits,
              duration: duration,
              style: AppNumerals.style(size, color: scheme.onSurface),
            ),
            SizedBox(width: size > 60 ? 10 : 5),
            Text(
              unit,
              style: unitStyle?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodPicker extends StatefulWidget {
  const _PeriodPicker({
    required this.periods,
    required this.selected,
    required this.onChanged,
  });

  final List<StatsPeriod> periods;
  final StatsPeriod selected;
  final ValueChanged<StatsPeriod> onChanged;

  @override
  State<_PeriodPicker> createState() => _PeriodPickerState();
}

class _PeriodPickerState extends State<_PeriodPicker> {
  final _selected = GlobalKey();
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(_PeriodPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _selected.currentContext;
      if (chip == null || !chip.mounted || !_scroll.hasClients) return;
      _scroll.position.ensureVisible(
        chip.findRenderObject()!,
        alignment: 0.5,
        duration: AppMotion.of(chip, AppMotion.base),
        curve: AppMotion.move,
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SingleChildScrollView(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      // Chips run out under the screen edge instead of being cut off early.
      clipBehavior: Clip.none,
      child: Row(
        spacing: AppSpacing.xxs,
        children: [
          for (final period in widget.periods)
            if (period == widget.selected case final selected)
              Semantics(
                key: selected ? _selected : null,
                button: true,
                selected: selected,
                inMutuallyExclusiveGroup: true,
                child: InkWell(
                  onTap: () => widget.onChanged(period),
                  customBorder: const StadiumBorder(),
                  child: AnimatedContainer(
                    duration: AppMotion.of(context, AppMotion.base),
                    curve: AppMotion.move,
                    constraints: const BoxConstraints(
                      minHeight: 48,
                      minWidth: 48,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    alignment: Alignment.center,
                    decoration: ShapeDecoration(
                      color: selected
                          ? scheme.surfaceContainerHighest
                          : scheme.surfaceContainerHighest.withValues(alpha: 0),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      period.label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: selected
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// The one number of the period with its trend. While a stop is being read
/// in the chart, the number shows that stop.
class _Headline extends StatefulWidget {
  const _Headline({
    required this.data,
    required this.metric,
    required this.onMetric,
  });

  final PeriodInsights data;
  final DrivingMetric metric;
  final ValueChanged<DrivingMetric> onMetric;

  @override
  State<_Headline> createState() => _HeadlineState();
}

class _HeadlineState extends State<_Headline> {
  FuelLog? _scrubbed;

  @override
  void didUpdateWidget(_Headline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _scrubbed = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = widget.data;
    final metric = widget.metric;
    final average = metric.average(data.stats);
    final scrubbed = _scrubbed;
    final value = scrubbed == null ? average : metric.reading(scrubbed);
    final (icon, note) = _note(value, average);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricSwitch(metric: metric, onChanged: widget.onMetric),
        const SizedBox(height: AppSpacing.xl),
        Text(
          scrubbed == null ? 'Ø ${metric.label}' : _longDate(scrubbed),
          style: theme.textTheme.titleMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: _Figure(
            value: value,
            digits: metric.digits,
            unit: metric.unit,
            size: 92,
            duration: scrubbed == null ? AppMotion.count : AppMotion.quick,
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  icon,
                  size: 19,
                  color: scheme.onSurface,
                  applyTextScaling: true,
                ),
              ),
              const SizedBox(width: AppSpacing.xxs),
            ],
            Expanded(
              child: Text(
                note,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
        if (data.logs.length > 1) ...[
          const SizedBox(height: AppSpacing.xl),
          TrendChart(
            logs: data.logs,
            metric: metric,
            height: 190,
            onScrub: (log) => setState(() => _scrubbed = log),
          ),
        ],
      ],
    );
  }

  (IconData?, String) _note(double value, double average) {
    final data = widget.data;
    final metric = widget.metric;
    if (_scrubbed != null) {
      return switch (_difference(value, average)) {
        (_, null) => (null, 'Genau dein Schnitt in diesem Zeitraum'),
        (final icon, final amount?) => (
          icon,
          '$amount ${value > average ? 'über' : 'unter'} deinem Schnitt',
        ),
      };
    }
    final previous = data.previous;
    if (previous == null) {
      final stops = data.stats.validLogCount;
      return (
        null,
        stops == 1 ? 'Aus einem Tankstopp' : 'Aus $stops Tankstopps',
      );
    }
    final year = data.period.year;
    final before = year == null
        ? 'in den 12 Monaten davor'
        : (data.isPartialYear
              ? 'im gleichen Zeitraum ${year - 1}'
              : '${year - 1}');
    final old = metric.average(previous);
    return switch (_difference(value, old)) {
      (_, null) => (null, 'Genauso viel wie $before'),
      (final icon, final amount?) => (
        icon,
        '$amount ${value > old ? 'mehr' : 'weniger'} als $before',
      ),
    };
  }

  /// Null when both numbers read the same on screen.
  (IconData?, String?) _difference(double a, double b) {
    final digits = widget.metric.digits;
    final factor = math.pow(10, digits);
    final steps = (a * factor).round() - (b * factor).round();
    if (steps == 0) return (null, null);
    return (
      steps > 0 ? Icons.north_east_rounded : Icons.south_east_rounded,
      '${formatMetric(steps.abs() / factor, digits)} ${widget.metric.unit}',
    );
  }
}

/// Money per month as columns of diesel. Tapping or sliding across them
/// reads a single month.
class _Spending extends StatefulWidget {
  const _Spending({required this.data, required this.metric});

  final PeriodInsights data;
  final DrivingMetric metric;

  @override
  State<_Spending> createState() => _SpendingState();
}

class _SpendingState extends State<_Spending> {
  static const _columnHeight = 148.0;
  int? _selected;

  @override
  void didUpdateWidget(_Spending oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _selected = null;
  }

  void _select(int? index) {
    if (index == _selected) return;
    HapticFeedback.selectionClick();
    setState(() => _selected = index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final buckets = widget.data.buckets;
    final selected = _selected;
    final bucket = selected == null ? null : buckets[selected];
    final stats = bucket?.stats;
    final strong = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w700,
    );
    final facts = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: widget.data.period.isAll
                ? 'Ausgaben je Jahr'
                : 'Ausgaben je Monat',
          ),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: _Figure(
              value: bucket == null ? widget.data.monthlyCosts : bucket.costs,
              digits: bucket == null ? 0 : 2,
              unit: '€',
              size: 44,
              duration: AppMotion.base,
            ),
          ),
          SmoothHeight(
            alignment: Alignment.topLeft,
            child: Wrap(
              spacing: AppSpacing.sm,
              children: [
                if (bucket == null)
                  Text('im Schnitt pro Monat', style: facts)
                else ...[
                  Text(_bucketName(bucket), style: strong),
                  if (stats == null)
                    Text('Kein Tankstopp', style: facts)
                  else ...[
                    Text('${formatMetric(stats.totalKm, 0)} km', style: facts),
                    Text(
                      '${formatMetric(stats.totalLiters, 1)} L',
                      style: facts,
                    ),
                    Text(
                      '${formatMetric(widget.metric.average(stats), widget.metric.digits)} ${widget.metric.unit}',
                      style: facts,
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          _columns(context, buckets),
        ],
      ),
    );
  }

  Widget _columns(BuildContext context, List<PeriodBucket> buckets) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final most = buckets.map((b) => b.costs).fold(0.0, math.max);
    final peak = buckets.indexWhere((b) => b.costs == most);
    final label = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      letterSpacing: 0,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final slot = constraints.maxWidth / buckets.length;
        int at(Offset position) =>
            (position.dx / slot).floor().clamp(0, buckets.length - 1);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final index = at(details.localPosition);
            _select(index == _selected ? null : index);
          },
          onHorizontalDragStart: (d) => _select(at(d.localPosition)),
          onHorizontalDragUpdate: (d) => _select(at(d.localPosition)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The tallest column names the scale.
              ExcludeSemantics(
                child: Align(
                  alignment: Alignment(
                    buckets.length == 1
                        ? 0
                        : 2 * peak / (buckets.length - 1) - 1,
                    0,
                  ),
                  child: Text('${formatMetric(most, 0)} €', style: label),
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Row(
                children: [
                  for (final (index, bucket) in buckets.indexed)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: index == _selected,
                        label:
                            '${_bucketName(bucket)}: ${formatMetric(bucket.costs, 2)} €',
                        onTap: () => _select(index),
                        excludeSemantics: true,
                        child: Column(
                          children: [
                            AnimatedOpacity(
                              duration: AppMotion.of(context, AppMotion.base),
                              opacity: _selected == null || _selected == index
                                  ? 1
                                  : 0.36,
                              child: SizedBox(
                                width: math.min(24, slot * 0.72),
                                height: _columnHeight,
                                child: LiquidTank(
                                  key: ValueKey(index),
                                  level: most > 0 ? bucket.costs / most : 0,
                                  color: scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(7),
                                  waveHeight: 3,
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                bucket.isYear
                                    ? '${bucket.start.year}'
                                    : _monthNames[bucket.start.month - 1][0],
                                style: index == _selected
                                    ? label?.copyWith(
                                        color: scheme.onSurface,
                                        fontWeight: FontWeight.w800,
                                      )
                                    : label,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.stats});

  final FuelLogStatistics stats;

  @override
  Widget build(BuildContext context) {
    Widget item(String label, double value, int digits, String unit) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: _quiet(context)),
        const SizedBox(height: AppSpacing.xxs),
        _Figure(value: value, digits: digits, unit: unit, size: 34),
      ],
    );
    return ResponsiveMetricGrid(
      minItemWidth: 140,
      minItemHeight: 0,
      spacing: AppSpacing.lg,
      children: [
        item('Kosten', stats.totalCosts, 2, '€'),
        item('Strecke', stats.totalKm, 0, 'km'),
        item('Getankt', stats.totalLiters, 1, 'L'),
        item('Ø Literpreis', stats.averagePricePerLiter, 3, '€'),
      ],
    );
  }
}

/// Yearly averages lie close together, so bars from zero would all look the
/// same. A dot shows the distance to the overall average instead.
class _Years extends StatelessWidget {
  const _Years({
    required this.years,
    required this.metric,
    required this.overall,
    required this.selected,
    required this.onSelected,
  });

  final Map<String, FuelLogStatistics> years;
  final DrivingMetric metric;
  final double overall;
  final int? selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    // Symmetric around the average, so left is always less than usual.
    var reach = metric == DrivingMetric.price ? 0.03 : 0.4;
    for (final stats in years.values) {
      reach = math.max(reach, (metric.average(stats) - overall).abs());
    }
    return AppSurfaceCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: SectionHeader(
              title: 'Jahre im Vergleich',
              subtitle:
                  '${metric.label} in ${metric == DrivingMetric.cost ? '€' : metric.unit}, Linie: Ø ${formatMetric(overall, metric.digits)}',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in years.entries.toList().reversed)
            if ((int.parse(entry.key), metric.average(entry.value)) case (
              final year,
              final value,
            ))
              Semantics(
                button: true,
                selected: year == selected,
                label:
                    '$year: ${formatMetric(value, metric.digits)} ${metric.unit}, ${_stops(entry.value)}',
                onTap: () => onSelected(year),
                excludeSemantics: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => onSelected(year),
                    child: ColoredBox(
                      color: year == selected
                          ? scheme.surfaceContainerHigh
                          : Colors.transparent,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.lg,
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: 56,
                                  minWidth: math.min(scaler.scale(70), 110),
                                  maxWidth: 110,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$year',
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        _stops(entry.value),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween(end: (value - overall) / reach),
                                  duration: AppMotion.of(
                                    context,
                                    AppMotion.slow,
                                  ),
                                  curve: AppMotion.move,
                                  builder: (_, offset, _) => CustomPaint(
                                    size: Size.infinite,
                                    painter: _OffsetPainter(
                                      offset: offset,
                                      color: metric.accent(scheme),
                                      axis: scheme.outline,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              MediaQuery.withClampedTextScaling(
                                maxScaleFactor: 1.4,
                                child: Text(
                                  formatMetric(value, metric.digits),
                                  style: AppNumerals.style(
                                    26,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  static String _stops(FuelLogStatistics stats) =>
      stats.validLogCount == 1 ? '1 Stopp' : '${stats.validLogCount} Stopps';
}

class _OffsetPainter extends CustomPainter {
  const _OffsetPainter({
    required this.offset,
    required this.color,
    required this.axis,
  });

  /// -1 to 1, zero is the overall average.
  final double offset;
  final Color color;
  final Color axis;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 6.0;
    final center = size.center(Offset.zero);
    final end = center.translate(offset * (size.width / 2 - radius), 0);
    canvas
      ..drawLine(
        Offset(center.dx, 0),
        Offset(center.dx, size.height),
        Paint()
          ..color = axis
          ..strokeWidth = 1,
      )
      ..drawLine(
        center,
        end,
        Paint()
          ..color = color.withValues(alpha: 0.5)
          ..strokeWidth = 3,
      )
      ..drawCircle(end, radius, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_OffsetPainter old) =>
      old.offset != offset || old.color != color || old.axis != axis;
}

class _TripComputer extends StatelessWidget {
  const _TripComputer({required this.deviation});

  final ComputerDeviation deviation;

  @override
  Widget build(BuildContext context) {
    final shown = formatMetric(deviation.computer, 1);
    final real = formatMetric(deviation.calculated, 1);
    // Subtract what the sentence below shows, so the numbers add up.
    final steps =
        (deviation.computer * 10).round() - (deviation.calculated * 10).round();
    final amount = steps.abs() / 10;
    final exact = steps == 0;
    final stops = deviation.stops;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Bordcomputer'),
        const SizedBox(height: AppSpacing.xs),
        if (exact)
          Text('Zeigt ziemlich genau, was du tankst.', style: _quiet(context))
        else
          Align(
            alignment: Alignment.centerLeft,
            child: _Figure(
              value: amount,
              digits: 1,
              unit: 'L/100 km ${steps < 0 ? 'zu wenig' : 'zu viel'}',
              size: 44,
            ),
          ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          'Er zeigt im Schnitt $shown, getankt hast du $real. '
          '${stops == 1 ? 'Grundlage ist ein Tankstopp.' : 'Grundlage sind $stops Tankstopps.'}',
          style: _quiet(context),
        ),
      ],
    );
  }
}

class _Records extends StatelessWidget {
  const _Records({required this.records, required this.open});

  final LogbookRecords records;
  final Widget Function(FuelLog log, Widget child) open;

  @override
  Widget build(BuildContext context) {
    final conspicuous = records.conspicuous;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Bestwerte'),
        const SizedBox(height: AppSpacing.md),
        ResponsiveMetricGrid(
          minItemWidth: 140,
          minItemHeight: 0,
          maxColumns: 2,
          children: [
            if (records.thriftiest case final log?)
              _tile(
                context,
                'Sparsamste Fahrt',
                log,
                log.consumptionCalculated!,
                1,
                'L/100 km',
              ),
            if (records.cheapest case final log?)
              _tile(
                context,
                'Günstigster Liter',
                log,
                log.costs / log.liters,
                3,
                '€',
              ),
            if (records.priciest case final log?)
              _tile(context, 'Teuerste Füllung', log, log.costs, 2, '€'),
            if (records.longest case final log?)
              _tile(
                context,
                'Längste Strecke',
                log,
                log.tripKm,
                log.tripKm == log.tripKm.roundToDouble() ? 0 : 1,
                'km',
              ),
          ],
        ),
        if (conspicuous.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(
            conspicuous.length == 1
                ? 'Ein Eintrag hat auffällige Werte und zählt hier nicht mit. Stimmt er?'
                : '${conspicuous.length} Einträge haben auffällige Werte und zählen hier nicht mit. Stimmen sie?',
            style: _quiet(context),
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final log in conspicuous.reversed.take(3))
            open(log, _ConspicuousEntry(log: log)),
        ],
      ],
    );
  }

  Widget _tile(
    BuildContext context,
    String label,
    FuelLog log,
    double value,
    int digits,
    String unit,
  ) {
    return PressScale(
      child: open(
        log,
        ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: _quiet(context)),
                const SizedBox(height: AppSpacing.xs),
                _Figure(value: value, digits: digits, unit: unit, size: 36),
                const SizedBox(height: AppSpacing.xxs),
                Text(formatAppDate(log.date), style: _quiet(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConspicuousEntry extends StatelessWidget {
  const _ConspicuousEntry({required this.log});

  final FuelLog log;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: AppSpacing.sm,
              children: [
                Text(
                  formatAppDate(log.date),
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  '${formatMetric(log.tripKm, 1)} km, ${formatMetric(log.liters, 1)} L',
                  style: _quiet(context),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// Grows any part of the page into the stop behind it.
class _EntryMorph extends StatelessWidget {
  const _EntryMorph({
    required this.log,
    required this.book,
    required this.repository,
    required this.onSaved,
    required this.child,
  });

  final FuelLog log;
  final Logbook book;
  final FuelLogRepository? repository;
  final Future<void> Function() onSaved;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MorphOpen<bool>(
      onClosed: (saved) {
        if (saved == true) onSaved();
      },
      openBuilder: (_) => EntryDetailScreen(
        log: log,
        photos: book.photosFor(log.id),
        photoError: book.photoError,
        repository: repository,
      ),
      closedBuilder: (context, open) => Semantics(
        button: true,
        child: InkWell(
          onTap: () {
            HapticFeedback.lightImpact();
            open();
          },
          child: child,
        ),
      ),
    );
  }
}

const _monthNames = [
  'Januar',
  'Februar',
  'März',
  'April',
  'Mai',
  'Juni',
  'Juli',
  'August',
  'September',
  'Oktober',
  'November',
  'Dezember',
];

String _bucketName(PeriodBucket bucket) => bucket.isYear
    ? '${bucket.start.year}'
    : '${_monthNames[bucket.start.month - 1]} ${bucket.start.year}';

String _longDate(FuelLog log) {
  final day = logDay(log);
  return '${day.day}. ${_monthNames[day.month - 1]} ${day.year}';
}
