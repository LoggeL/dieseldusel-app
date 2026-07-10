import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../services/database.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/stat_card.dart';
import 'berechnungsgrundlagen_screen.dart';

enum _StatsPeriod { overall, monthly, yearly }

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key, this.revision = 0});

  final int revision;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  final _db = DatabaseService();
  Map<String, double> _stats = const {};
  List<FuelLog> _logs = const [];
  _StatsPeriod _period = _StatsPeriod.overall;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void didUpdateWidget(covariant StatisticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _loadData();
  }

  Future<void> _loadData() async {
    try {
      final values = await Future.wait([_db.getStats(), _db.getAllLogs()]);
      if (!mounted) return;
      setState(() {
        _stats = values[0] as Map<String, double>;
        _logs = values[1] as List<FuelLog>;
        _isLoading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Die Statistik konnte gerade nicht berechnet werden.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.lg,
                AppSpacing.page,
                AppSpacing.md,
              ),
              child: PageIntro(
                eyebrow: 'Auswertung',
                title: 'Statistik',
                subtitle: 'Trends statt Zahlenfriedhof.',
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
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                0,
                AppSpacing.page,
                AppSpacing.md,
              ),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<_StatsPeriod>(
                  segments: const [
                    ButtonSegment(
                      value: _StatsPeriod.overall,
                      label: Text('Gesamt'),
                      icon: Icon(Icons.insights_rounded),
                    ),
                    ButtonSegment(
                      value: _StatsPeriod.monthly,
                      label: Text('Monate'),
                      icon: Icon(Icons.calendar_view_month_rounded),
                    ),
                    ButtonSegment(
                      value: _StatsPeriod.yearly,
                      label: Text('Jahre'),
                      icon: Icon(Icons.calendar_today_rounded),
                    ),
                  ],
                  selected: {_period},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) {
                    setState(() => _period = selection.first);
                  },
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadData,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  child: _buildContent(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return ListView(
        key: const ValueKey('statistics-loading'),
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 260),
          Center(child: CircularProgressIndicator()),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        key: const ValueKey('statistics-error'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpacing.page),
        children: [
          StatusBanner(
            title: 'Auswertung nicht möglich',
            message: _error!,
            isError: true,
            icon: Icons.query_stats_rounded,
          ),
        ],
      );
    }
    if (_logs.isEmpty) {
      return ListView(
        key: const ValueKey('statistics-empty'),
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(
            height: 500,
            child: AppEmptyState(
              icon: Icons.insights_rounded,
              title: 'Noch keine Trends',
              message:
                  'Nach dem ersten Tankstopp zeigen wir hier Verbrauch, Kosten und Entwicklung.',
            ),
          ),
        ],
      );
    }

    return switch (_period) {
      _StatsPeriod.overall => _OverallStatistics(
        key: const ValueKey('statistics-overall'),
        stats: _stats,
        logs: _logs,
      ),
      _StatsPeriod.monthly => _PeriodStatistics(
        key: const ValueKey('statistics-monthly'),
        title: 'Monatsverlauf',
        subtitle: 'Die letzten zwölf Monate',
        groups: _groupLogs(_logs, yearly: false),
        monthMode: true,
      ),
      _StatsPeriod.yearly => _PeriodStatistics(
        key: const ValueKey('statistics-yearly'),
        title: 'Jahresvergleich',
        subtitle: 'Langfristige Entwicklung',
        groups: _groupLogs(_logs, yearly: true),
        monthMode: false,
      ),
    };
  }
}

class _OverallStatistics extends StatelessWidget {
  const _OverallStatistics({
    super.key,
    required this.stats,
    required this.logs,
  });

  final Map<String, double> stats;
  final List<FuelLog> logs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final validLogs = logs
        .where(
          (log) =>
              log.isValidForStatistics && log.consumptionCalculated != null,
        )
        .toList()
        .reversed
        .toList();
    final averageConsumption = stats['avg_consumption'] ?? 0;
    final bcConsumption = stats['avg_consumption_bc'] ?? 0;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.page,
        0,
        AppSpacing.page,
        AppSpacing.xxl,
      ),
      children: [
        AppSurfaceCard(
          color: theme.colorScheme.primaryContainer,
          borderColor: theme.colorScheme.primary.withValues(alpha: 0.4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ø REALVERBRAUCH',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '${_number(averageConsumption, 1)} L/100 km',
                style: theme.textTheme.displaySmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                bcConsumption > 0
                    ? 'Bordcomputer: ${_number(bcConsumption, 1)} L/100 km'
                    : 'Gewichtet über ${logs.length} ${logs.length == 1 ? "Tankstopp" : "Tankstopps"}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer.withValues(
                    alpha: 0.72,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        ResponsiveMetricGrid(
          children: [
            StatCard(
              title: 'Gesamtkosten',
              value: '${_number(stats['total_costs'] ?? 0, 2)} €',
              icon: Icons.payments_outlined,
              accent: theme.colorScheme.secondary,
              compact: true,
            ),
            StatCard(
              title: 'Gefahren',
              value: '${_number(stats['total_km'] ?? 0, 0)} km',
              icon: Icons.route_rounded,
              compact: true,
            ),
            StatCard(
              title: 'Getankt',
              value: '${_number(stats['total_liters'] ?? 0, 1)} L',
              icon: Icons.local_gas_station_rounded,
              accent: theme.colorScheme.secondary,
              compact: true,
            ),
            StatCard(
              title: 'Ø Literpreis',
              value: '${_number(stats['avg_price'] ?? 0, 3)} €',
              icon: Icons.sell_outlined,
              compact: true,
            ),
          ],
        ),
        if (validLogs.length >= 2) ...[
          const SizedBox(height: AppSpacing.xxl),
          const SectionHeader(
            title: 'Verbrauch im Verlauf',
            subtitle: 'L/100 km pro Tankstopp',
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSurfaceCard(
            padding: const EdgeInsets.fromLTRB(12, 22, 18, 10),
            child: Semantics(
              label:
                  'Liniendiagramm mit ${validLogs.length} Verbrauchswerten. Durchschnitt ${_number(averageConsumption, 1)} Liter pro 100 Kilometer.',
              child: ExcludeSemantics(
                child: SizedBox(
                  height: 230,
                  child: _ConsumptionLineChart(logs: validLogs),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xxl),
        SectionHeader(
          title: 'Kurz erklärt',
          subtitle: 'So entstehen deine Kennzahlen',
          action: TextButton(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => const BerechnungsgrundlagenScreen(),
              ),
            ),
            child: const Text('Details'),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        const StatusBanner(
          title: 'Gewichtete Werte',
          message:
              'Verbrauch und Preis berücksichtigen die tatsächlich gefahrenen Kilometer und getankten Liter.',
          icon: Icons.balance_rounded,
        ),
      ],
    );
  }
}

class _PeriodStatistics extends StatelessWidget {
  const _PeriodStatistics({
    super.key,
    required this.title,
    required this.subtitle,
    required this.groups,
    required this.monthMode,
  });

  final String title;
  final String subtitle;
  final Map<String, _PeriodData> groups;
  final bool monthMode;

  @override
  Widget build(BuildContext context) {
    final entries = groups.entries.toList();
    final chartEntries = entries.length > 6
        ? entries.sublist(entries.length - 6)
        : entries;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.page,
        0,
        AppSpacing.page,
        AppSpacing.xxl,
      ),
      children: [
        SectionHeader(title: title, subtitle: subtitle),
        const SizedBox(height: AppSpacing.sm),
        if (chartEntries.isNotEmpty)
          AppSurfaceCard(
            padding: const EdgeInsets.fromLTRB(10, 20, 16, 8),
            child: Semantics(
              label:
                  'Balkendiagramm mit ${chartEntries.length} Zeiträumen und deren Durchschnittsverbrauch.',
              child: ExcludeSemantics(
                child: SizedBox(
                  height: 230,
                  child: _PeriodBarChart(
                    entries: chartEntries,
                    monthMode: monthMode,
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.xxl),
        SectionHeader(
          title: monthMode ? 'Monatswerte' : 'Jahreswerte',
          subtitle: 'Kosten, Strecke und Kraftstoff',
        ),
        const SizedBox(height: AppSpacing.sm),
        ...entries.reversed.map(
          (entry) => Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: _PeriodCard(
              label: monthMode ? _monthLabel(entry.key) : entry.key,
              data: entry.value,
            ),
          ),
        ),
      ],
    );
  }
}

class _PeriodCard extends StatelessWidget {
  const _PeriodCard({required this.label, required this.data});

  final String label;
  final _PeriodData data;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  '${_number(data.consumption, 1)} L/100 km',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AppDataRow(
            label: 'Kosten',
            value: '${_number(data.costs, 2)} €',
            icon: Icons.payments_outlined,
            accent: Theme.of(context).colorScheme.secondary,
          ),
          AppDataRow(
            label: 'Strecke',
            value: '${_number(data.kilometers, 0)} km',
            icon: Icons.route_rounded,
          ),
          AppDataRow(
            label: 'Kraftstoff',
            value: '${_number(data.liters, 1)} L',
            icon: Icons.local_gas_station_rounded,
            accent: Theme.of(context).colorScheme.secondary,
          ),
        ],
      ),
    );
  }
}

class _ConsumptionLineChart extends StatelessWidget {
  const _ConsumptionLineChart({required this.logs});

  final List<FuelLog> logs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final values = logs.map((log) => log.consumptionCalculated!).toList();
    final min = values.reduce((a, b) => a < b ? a : b);
    final max = values.reduce((a, b) => a > b ? a : b);
    return LineChart(
      LineChartData(
        minY: (min - 0.8).clamp(0.0, double.infinity).toDouble(),
        maxY: max + 0.8,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: scheme.outlineVariant, dashArray: [4, 5]),
        ),
        titlesData: _axisTitles(theme),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: values
                .asMap()
                .entries
                .map((entry) => FlSpot(entry.key.toDouble(), entry.value))
                .toList(),
            isCurved: true,
            curveSmoothness: 0.22,
            color: scheme.primary,
            barWidth: 3,
            isStrokeCapRound: true,
            dotData: FlDotData(show: values.length <= 8),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.primary.withValues(alpha: 0.22),
                  scheme.primary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
      ),
      duration: const Duration(milliseconds: 450),
    );
  }
}

class _PeriodBarChart extends StatelessWidget {
  const _PeriodBarChart({required this.entries, required this.monthMode});

  final List<MapEntry<String, _PeriodData>> entries;
  final bool monthMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return BarChart(
      BarChartData(
        alignment: BarChartAlignment.spaceAround,
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: scheme.outlineVariant, dashArray: [4, 5]),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 42,
              getTitlesWidget: (value, _) => Text(
                _number(value, 1),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 34,
              getTitlesWidget: (value, _) {
                final index = value.toInt();
                if (index < 0 || index >= entries.length) {
                  return const SizedBox.shrink();
                }
                final key = entries[index].key;
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    monthMode ? _shortMonthLabel(key) : key,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                );
              },
            ),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => scheme.surfaceContainerHigh,
            getTooltipItem: (group, _, rod, _) => BarTooltipItem(
              '${_number(rod.toY, 1)} L/100 km',
              theme.textTheme.labelMedium!.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        barGroups: entries.asMap().entries.map((entry) {
          return BarChartGroupData(
            x: entry.key,
            barRods: [
              BarChartRodData(
                toY: entry.value.value.consumption,
                width: 22,
                color: scheme.primary,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(8),
                ),
              ),
            ],
          );
        }).toList(),
      ),
      duration: const Duration(milliseconds: 420),
    );
  }
}

FlTitlesData _axisTitles(ThemeData theme) {
  return FlTitlesData(
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 42,
        getTitlesWidget: (value, _) => Text(
          _number(value, 1),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    ),
    bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
  );
}

Map<String, _PeriodData> _groupLogs(
  List<FuelLog> logs, {
  required bool yearly,
}) {
  final result = <String, _PeriodData>{};
  for (final log in logs) {
    if (!log.isValidForStatistics) continue;
    final date = tryParseAppDate(log.date);
    if (date == null) continue;
    final key = yearly
        ? date.year.toString()
        : '${date.year}-${date.month.toString().padLeft(2, '0')}';
    result.putIfAbsent(key, _PeriodData.new).add(log);
  }
  final entries = result.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return Map.fromEntries(entries);
}

class _PeriodData {
  double costs = 0;
  double kilometers = 0;
  double liters = 0;
  double _validKilometers = 0;
  double _validLiters = 0;

  void add(FuelLog log) {
    if (!log.isValidForStatistics) return;
    costs += log.costs;
    kilometers += log.tripKm;
    liters += log.liters;
    _validKilometers += log.tripKm;
    _validLiters += log.liters;
  }

  double get consumption =>
      _validKilometers > 0 ? _validLiters / _validKilometers * 100 : 0;
}

String _number(double value, int digits) {
  return value.toStringAsFixed(digits).replaceAll('.', ',');
}

String _monthLabel(String key) {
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
  final parts = key.split('-');
  final month = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;
  return '${months[month.clamp(1, 12) - 1]} ${parts.first}';
}

String _shortMonthLabel(String key) {
  const months = [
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
  final parts = key.split('-');
  final month = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;
  return '${months[month.clamp(1, 12) - 1]}\n${parts.first.substring(2)}';
}
