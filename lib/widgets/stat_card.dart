import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/fuel_log_statistics.dart';
import '../models/logbook.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import 'app_ui.dart';

/// Both charts use the same definitions. Callers pass only validated logs.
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

class MetricMenu extends StatelessWidget {
  const MetricMenu({super.key, required this.metric, required this.onChanged});

  final DrivingMetric metric;
  final ValueChanged<DrivingMetric> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopupMenuButton<DrivingMetric>(
      tooltip: 'Kennzahl wählen',
      initialValue: metric,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final option in DrivingMetric.values)
          PopupMenuItem(
            value: option,
            child: Row(
              children: [
                Icon(
                  option.icon,
                  color: option.accent(theme.colorScheme),
                  size: 19,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(option.label)),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                'Ø ${metric.label}',
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Icon(
              Icons.expand_more_rounded,
              size: 20,
              color: metric.accent(theme.colorScheme),
            ),
          ],
        ),
      ),
    );
  }
}

/// One instrument surface for the selected average and its trend. Only the
/// displayed points are limited on the dashboard, never the overall average.
class DrivingSummary extends StatelessWidget {
  const DrivingSummary({
    super.key,
    required this.book,
    required this.metric,
    required this.onChanged,
    this.recent = false,
  });

  final Logbook book;
  final DrivingMetric metric;
  final ValueChanged<DrivingMetric> onChanged;
  final bool recent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = metric.accent(scheme);
    final stats = book.stats;
    final logs = recent ? book.validLogs.take(10).toList() : book.validLogs;
    final captionStyle = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.lg,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadii.large),
        border: Border.all(color: scheme.outlineVariant),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              color.withValues(alpha: 0.095),
              scheme.surfaceContainer,
            ),
            scheme.surfaceContainer,
            scheme.surfaceContainerLow,
          ],
          stops: const [0, 0.63, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: MetricMenu(metric: metric, onChanged: onChanged),
              ),
              Icon(metric.icon, color: color, size: 23),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatMetric(metric.average(stats), metric.digits),
                  style: theme.textTheme.displayMedium?.copyWith(color: color),
                ),
              ),
              Text(
                metric.unit,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (!recent &&
              metric == DrivingMetric.consumption &&
              stats.averageBordcomputerConsumption > 0)
            Text(
              'Bordcomputer Ø ${formatMetric(stats.averageBordcomputerConsumption, 1)} L/100 km',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.secondary,
              ),
            ),
          if (logs.length > 1) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              recent
                  ? 'Verlauf der letzten ${logs.length} Tankstopps'
                  : '${logs.length} Tankstopps',
              style: captionStyle,
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              height: recent ? 108 : 180,
              child: Semantics(
                label:
                    '${metric.label} für ${logs.length} Tankstopps in ${metric.unit}.',
                excludeSemantics: true,
                child: _TrendChart(
                  key: ValueKey((metric, logs.length)),
                  logs: logs.reversed.toList(),
                  metric: metric,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpacing.xs,
              children: [
                Text(formatAppDate(logs.last.date), style: captionStyle),
                Text(formatAppDate(logs.first.date), style: captionStyle),
              ],
            ),
          ],
          const Divider(height: AppSpacing.xxl),
          _Totals(stats: stats, detailed: !recent),
        ],
      ),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.stats, required this.detailed});

  final FuelLogStatistics stats;
  final bool detailed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ResponsiveMetricGrid(
      minItemWidth: 134,
      minItemHeight: 0,
      maxColumns: detailed ? 4 : 2,
      children: [
        MetricCard(
          label: 'Gesamtkosten',
          value: '${formatMetric(stats.totalCosts, 2)} €',
          icon: Icons.payments_outlined,
          accent: scheme.secondary,
          compact: true,
        ),
        MetricCard(
          label: 'Strecke',
          value: '${formatMetric(stats.totalKm, 0)} km',
          icon: Icons.route_rounded,
          compact: true,
        ),
        if (detailed) ...[
          MetricCard(
            label: 'Ø Literpreis',
            value: '${formatMetric(stats.averagePricePerLiter, 3)} €',
            icon: Icons.sell_outlined,
            accent: scheme.secondary,
            compact: true,
          ),
          MetricCard(
            label: 'Getankt',
            value: '${formatMetric(stats.totalLiters, 1)} L',
            icon: Icons.local_gas_station_rounded,
            compact: true,
          ),
        ],
      ],
    );
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({super.key, required this.logs, required this.metric});

  final List<FuelLog> logs;
  final DrivingMetric metric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = metric.accent(scheme);
    final values = logs.map(metric.reading).toList();
    final min = values.reduce(math.min);
    final max = values.reduce(math.max);
    final padding = math.max(
      metric == DrivingMetric.price ? 0.025 : 0.35,
      (max - min) * 0.18,
    );
    final axisDigits = metric == DrivingMetric.price ? 2 : 1;
    return LineChart(
      LineChartData(
        minY: math.max(0, min - padding),
        maxY: max + padding,
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(
            color: scheme.outline,
            strokeWidth: 0.7,
            dashArray: [3, 5],
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              minIncluded: false,
              maxIncluded: false,
              reservedSize: MediaQuery.textScalerOf(context).scale(36),
              getTitlesWidget: (v, _) => Text(
                formatMetric(v, axisDigits),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: const AxisTitles(),
        ),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (final (index, value) in values.indexed)
                FlSpot(index.toDouble(), value),
            ],
            color: color,
            barWidth: values.length <= 10 ? 2.8 : 2,
            isStrokeCapRound: true,
            isStrokeJoinRound: true,
            dotData: FlDotData(
              show: values.length <= 10,
              getDotPainter: (_, _, _, index) => FlDotCirclePainter(
                radius: index == values.length - 1 ? 4.5 : 2.5,
                color: color,
                strokeWidth: index == values.length - 1 ? 3 : 1.5,
                strokeColor: scheme.surfaceContainer,
              ),
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  color.withValues(alpha: 0.30),
                  color.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipColor: (_) => scheme.surfaceContainerHigh,
            getTooltipItems: (spots) => [
              for (final spot in spots)
                LineTooltipItem(
                  '${formatAppDate(logs[spot.spotIndex].date)}\n${formatMetric(spot.y, math.max(2, metric.digits))} ${metric.unit}',
                  theme.textTheme.labelMedium!.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
            ],
          ),
        ),
      ),
      duration: const Duration(milliseconds: 280),
    );
  }
}
