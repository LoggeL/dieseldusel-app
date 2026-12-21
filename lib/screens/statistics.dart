import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/fuel_log_statistics.dart';
import '../models/logbook.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/stat_card.dart';
import 'berechnungsgrundlagen_screen.dart';

enum _StatsPeriod { overall, monthly, yearly }

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({
    super.key,
    required this.book,
    required this.onRefresh,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  _StatsPeriod _period = _StatsPeriod.overall;
  DrivingMetric _metric = DrivingMetric.consumption;

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final monthly = _period == _StatsPeriod.monthly;
    final overall = _period == _StatsPeriod.overall;
    final entries = overall
        ? const <MapEntry<String, FuelLogStatistics>>[]
        : (monthly ? book.months : book.years).entries
              .toList()
              .reversed
              .toList();
    final ignored = book.stats.ignoredLogCount;
    return LogbookPage(
      key: ValueKey(_period),
      onRefresh: widget.onRefresh,
      header: PageIntro(
        title: 'Statistik',
        trailing: IconButton.outlined(
          tooltip: 'Berechnungsgrundlagen',
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => const BerechnungsgrundlagenScreen(),
            ),
          ),
          icon: const Icon(Icons.calculate_outlined),
        ),
      ),
      controls: SegmentedButton<_StatsPeriod>(
        style: SegmentedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          minimumSize: const Size(0, 48),
          selectedBackgroundColor: Theme.of(
            context,
          ).colorScheme.primaryContainer,
          selectedForegroundColor: Theme.of(context).colorScheme.primary,
        ),
        segments: const [
          ButtonSegment(value: _StatsPeriod.overall, label: Text('Gesamt')),
          ButtonSegment(value: _StatsPeriod.monthly, label: Text('Monate')),
          ButtonSegment(value: _StatsPeriod.yearly, label: Text('Jahre')),
        ],
        selected: {_period},
        showSelectedIcon: false,
        onSelectionChanged: (selection) {
          setState(() => _period = selection.first);
        },
      ),
      list: entries.isEmpty
          ? null
          : SliverList.separated(
              itemCount: entries.length,
              separatorBuilder: (_, _) => const Divider(),
              itemBuilder: (_, index) {
                final entry = entries[index];
                return _PeriodRow(
                  label: monthly ? _monthLabel(entry.key) : entry.key,
                  data: entry.value,
                  metric: _metric,
                );
              },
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
        else if (book.validLogs.isEmpty)
          const StatusBanner(
            title: 'Noch keine Auswertung',
            message: 'Ergänze die fehlenden Werte im Verlauf.',
          )
        else ...[
          if (overall)
            DrivingSummary(
              book: book,
              metric: _metric,
              onChanged: (metric) => setState(() => _metric = metric),
            )
          else if (entries.isNotEmpty)
            _PeriodChart(
              entries: entries.take(6).toList().reversed.toList(),
              monthly: monthly,
              metric: _metric,
              onChanged: (metric) => setState(() => _metric = metric),
            ),
          if (ignored > 0) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              ignored == 1
                  ? 'Ein unvollständiger Tankstopp ist nur im Verlauf sichtbar.'
                  : '$ignored unvollständige Tankstopps sind nur im Verlauf sichtbar.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (!overall) ...[
            const SizedBox(height: AppSpacing.xl),
            SectionHeader(title: monthly ? 'Monatswerte' : 'Jahreswerte'),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ],
    );
  }
}

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    required this.label,
    required this.data,
    required this.metric,
  });

  final String label;
  final FuelLogStatistics data;
  final DrivingMetric metric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              Text(label, style: theme.textTheme.titleMedium),
              Text(
                '${formatMetric(metric.average(data), metric.digits)} ${metric.unit}',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: metric.accent(theme.colorScheme),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          DefaultTextStyle(
            style: theme.textTheme.bodyMedium!.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            child: Wrap(
              spacing: AppSpacing.lg,
              runSpacing: AppSpacing.xs,
              children: [
                Text('${formatMetric(data.totalCosts, 2)} €'),
                Text('${formatMetric(data.totalKm, 0)} km'),
                Text('${formatMetric(data.totalLiters, 1)} L'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PeriodChart extends StatelessWidget {
  const _PeriodChart({
    required this.entries,
    required this.monthly,
    required this.metric,
    required this.onChanged,
  });

  final DrivingMetric metric;
  final ValueChanged<DrivingMetric> onChanged;

  final List<MapEntry<String, FuelLogStatistics>> entries;
  final bool monthly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final accent = metric.accent(scheme);
    final axisStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.15,
    );
    return AppSurfaceCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.md,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MetricMenu(metric: metric, onChanged: onChanged),
              Text(
                metric.unit,
                style: theme.textTheme.labelLarge?.copyWith(color: accent),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          LayoutBuilder(
            builder: (context, constraints) {
              final axisWidth = scaler.scale(36);
              final maxBars = math.max(
                1,
                ((constraints.maxWidth - axisWidth) / scaler.scale(34)).floor(),
              );
              final visible = entries
                  .skip(math.max(0, entries.length - maxBars))
                  .toList();
              return Semantics(
                label:
                    'Ø ${metric.label} pro ${monthly ? "Monat" : "Jahr"}. Werte in der Liste darunter.',
                excludeSemantics: true,
                child: SizedBox(
                  height: 160 + scaler.scale(monthly ? 38 : 24),
                  child: BarChart(
                    BarChartData(
                      alignment: BarChartAlignment.spaceAround,
                      minY: 0,
                      gridData: FlGridData(
                        drawVerticalLine: false,
                        getDrawingHorizontalLine: (_) => FlLine(
                          color: scheme.outlineVariant,
                          dashArray: [4, 5],
                        ),
                      ),
                      borderData: FlBorderData(show: false),
                      titlesData: FlTitlesData(
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            maxIncluded: false,
                            reservedSize: axisWidth,
                            getTitlesWidget: (v, _) => Text(
                              formatMetric(
                                v,
                                metric == DrivingMetric.price ? 2 : 1,
                              ),
                              style: axisStyle,
                            ),
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: scaler.scale(monthly ? 38 : 24),
                            getTitlesWidget: (v, _) {
                              final index = v.toInt();
                              if (index < 0 || index >= visible.length) {
                                return const SizedBox.shrink();
                              }
                              final key = visible[index].key;
                              return Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  monthly ? _monthLabel(key, short: true) : key,
                                  textAlign: TextAlign.center,
                                  style: axisStyle,
                                ),
                              );
                            },
                          ),
                        ),
                        topTitles: const AxisTitles(),
                        rightTitles: const AxisTitles(),
                      ),
                      barTouchData: BarTouchData(
                        touchTooltipData: BarTouchTooltipData(
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipColor: (_) => scheme.surfaceContainerHigh,
                          getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                            '${formatMetric(rod.toY, math.max(metric.digits, 2))} ${metric.unit}',
                            theme.textTheme.labelMedium!.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                      barGroups: [
                        for (final (index, entry) in visible.indexed)
                          BarChartGroupData(
                            x: index,
                            barRods: [
                              BarChartRodData(
                                toY: metric.average(entry.value),
                                width: 22,
                                color: index == visible.length - 1
                                    ? accent
                                    : accent.withValues(alpha: 0.55),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(6),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    duration: const Duration(milliseconds: 280),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

String _monthLabel(String key, {bool short = false}) {
  const months = [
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
  final month = months[int.parse(key.substring(5)) - 1];
  if (short) return '${month.substring(0, 3)}\n${key.substring(2, 4)}';
  return '$month ${key.substring(0, 4)}';
}
