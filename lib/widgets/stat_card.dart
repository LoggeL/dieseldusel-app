import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/fuel_log_statistics.dart';
import '../models/logbook.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import 'app_ui.dart';

/// Backwards-compatible metric card used throughout the statistics screens.
class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    this.accent,
    this.compact = false,
    this.footer,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color? accent;
  final bool compact;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    return MetricCard(
      label: title,
      value: value,
      icon: icon,
      accent: accent,
      compact: compact,
      footer: footer,
    );
  }
}

class TotalsGrid extends StatelessWidget {
  const TotalsGrid({super.key, required this.stats, this.detailed = false});

  final FuelLogStatistics stats;
  final bool detailed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ResponsiveMetricGrid(
      minItemHeight: 0,
      maxColumns: detailed ? 4 : 2,
      children: [
        StatCard(
          title: 'Gesamtkosten',
          value: '${formatMetric(stats.totalCosts, 2)} €',
          icon: Icons.payments_outlined,
          accent: scheme.secondary,
          compact: true,
        ),
        StatCard(
          title: 'Strecke',
          value: '${formatMetric(stats.totalKm, 0)} km',
          icon: Icons.route_rounded,
          compact: true,
        ),
        if (detailed) ...[
          StatCard(
            title: 'Ø Literpreis',
            value: '${formatMetric(stats.averagePricePerLiter, 3)} €',
            icon: Icons.sell_outlined,
            accent: scheme.secondary,
            compact: true,
          ),
          StatCard(
            title: 'Getankt',
            value: '${formatMetric(stats.totalLiters, 1)} L',
            icon: Icons.local_gas_station_rounded,
            compact: true,
          ),
        ],
      ],
    );
  }
}

class ConsumptionCard extends StatelessWidget {
  const ConsumptionCard({super.key, required this.book, this.recent = false});

  final Logbook book;
  final bool recent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stats = book.stats;
    final logs = recent ? book.validLogs.take(10).toList() : book.validLogs;
    final captionStyle = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return AppSurfaceCard(
      borderColor: scheme.primary.withValues(alpha: 0.22),
      color: Color.alphaBlend(
        scheme.primary.withValues(alpha: 0.035),
        scheme.surfaceContainer,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Ø Verbrauch gesamt', style: theme.textTheme.titleMedium),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatMetric(stats.averageConsumption, 1),
                  style: theme.textTheme.displayMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                    letterSpacing: -1.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                'L/100 km',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (!recent && stats.averageBordcomputerConsumption > 0)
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
                  ? 'Letzte ${logs.length} Tankstopps'
                  : '${logs.length} Tankstopps',
              style: captionStyle,
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              height: recent ? 104 : 180,
              child: Semantics(
                label:
                    'Verbrauch für ${logs.length} Tankstopps in Litern pro 100 Kilometer.',
                excludeSemantics: true,
                child: _ConsumptionChart(logs: logs.reversed.toList()),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    formatAppDate(logs.last.date),
                    style: captionStyle,
                  ),
                ),
                Flexible(
                  child: Text(
                    formatAppDate(logs.first.date),
                    style: captionStyle,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ConsumptionChart extends StatelessWidget {
  const _ConsumptionChart({required this.logs});

  final List<FuelLog> logs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final values = logs.map((log) => log.consumptionCalculated!).toList();
    final min = values.reduce(math.min);
    final max = values.reduce(math.max);
    final padding = math.max(0.35, (max - min) * 0.2);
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
              reservedSize: MediaQuery.textScalerOf(context).scale(34),
              getTitlesWidget: (v, _) => Text(
                formatMetric(v, 1),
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
            color: scheme.primary,
            barWidth: values.length <= 10 ? 2.8 : 2,
            isStrokeCapRound: true,
            isStrokeJoinRound: true,
            dotData: FlDotData(
              show: values.length <= 10,
              getDotPainter: (_, _, _, index) => FlDotCirclePainter(
                radius: index == values.length - 1 ? 4 : 2.5,
                color: scheme.primary,
                strokeWidth: 1.5,
                strokeColor: scheme.surfaceContainer,
              ),
            ),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.primary.withValues(alpha: 0.24),
                  scheme.primary.withValues(alpha: 0),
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
                  '${formatAppDate(logs[spot.spotIndex].date)}\n${formatMetric(spot.y, 2)} L/100 km',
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
