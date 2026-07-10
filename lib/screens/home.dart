import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../services/database.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import '../widgets/stat_card.dart';
import 'manual_entry.dart';
import 'scan.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.revision = 0,
    this.isActive = true,
    this.onDataChanged,
  });

  final int revision;
  final bool isActive;
  final VoidCallback? onDataChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _db = DatabaseService();
  Map<String, double> _stats = const {};
  FuelLog? _lastLog;
  List<FuelLog> _recentLogs = const [];
  int _entryCount = 0;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
    _checkUpdate();
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _loadData();
  }

  Future<void> _checkUpdate() async {
    final result = await AppUpdater.checkForUpdate();
    if (!mounted ||
        !widget.isActive ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (result.status == UpdateCheckStatus.updateAvailable &&
        result.update != null) {
      await AppUpdater.showUpdateDialog(
        context,
        result.update!,
        canShow: () =>
            mounted &&
            widget.isActive &&
            ModalRoute.of(context)?.isCurrent == true,
      );
    }
  }

  Future<void> _loadData() async {
    try {
      final values = await Future.wait([_db.getStats(), _db.getAllLogs()]);
      final stats = values[0] as Map<String, double>;
      final logs = values[1] as List<FuelLog>;
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _entryCount = logs.length;
        _lastLog = logs.isEmpty ? null : logs.first;
        _recentLogs = logs.take(10).toList().reversed.toList();
        _error = null;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Deine Daten konnten gerade nicht geladen werden.';
        _isLoading = false;
      });
    }
  }

  Future<void> _openManualEntry() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const ManualEntryScreen()),
    );
    if (changed == true) widget.onDataChanged?.call();
    await _loadData();
  }

  Future<void> _openScanner() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const ScanScreen()),
    );
    widget.onDataChanged?.call();
    await _loadData();
  }

  String _decimal(double value, int digits) {
    return value.toStringAsFixed(digits).replaceAll('.', ',');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _loadData,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.page,
              AppSpacing.lg,
              AppSpacing.page,
              AppSpacing.xxl,
            ),
            children: [
              PageIntro(
                eyebrow: 'Dein Fahrtenbuch',
                title: 'DieselDusel',
                subtitle:
                    'Kosten, Kilometer und Verbrauch – klar auf einen Blick.',
                trailing: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(AppRadii.medium),
                  ),
                  child: Icon(
                    Icons.local_gas_station_rounded,
                    color: theme.colorScheme.primary,
                    size: 28,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              ActionCard(
                title: 'Tankstopp scannen',
                subtitle: 'Kassenzettel und Cockpit fotografieren',
                icon: Icons.document_scanner_rounded,
                primary: true,
                onTap: _openScanner,
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _openManualEntry,
                  icon: const Icon(Icons.edit_note_rounded),
                  label: const Text('Eintrag manuell erfassen'),
                ),
              ),
              const SizedBox(height: AppSpacing.xxl),
              if (_isLoading)
                const _HomeLoading()
              else if (_error != null)
                StatusBanner(
                  title: 'Laden nicht möglich',
                  message: _error!,
                  icon: Icons.sync_problem_rounded,
                  isError: true,
                )
              else if (_entryCount == 0)
                AppSurfaceCard(
                  child: AppEmptyState(
                    icon: Icons.route_rounded,
                    title: 'Bereit für die erste Fahrt?',
                    message:
                        'Lege deinen ersten Tankstopp an. Danach entstehen hier automatisch Trends und Statistiken.',
                    actionLabel: 'Ersten Eintrag anlegen',
                    onAction: _openManualEntry,
                  ),
                )
              else ...[
                const SectionHeader(
                  title: 'Dein Überblick',
                  subtitle: 'Alle gespeicherten Tankstopps',
                ),
                const SizedBox(height: AppSpacing.sm),
                ResponsiveMetricGrid(
                  children: [
                    StatCard(
                      title: 'Gesamtkosten',
                      value: '${_decimal(_stats['total_costs'] ?? 0, 2)} €',
                      icon: Icons.payments_outlined,
                      accent: theme.colorScheme.secondary,
                      compact: true,
                    ),
                    StatCard(
                      title: 'Gefahren',
                      value: '${_decimal(_stats['total_km'] ?? 0, 0)} km',
                      icon: Icons.route_rounded,
                      compact: true,
                    ),
                    StatCard(
                      title: 'Ø Verbrauch',
                      value:
                          '${_decimal(_stats['avg_consumption'] ?? 0, 1)} L/100 km',
                      icon: Icons.speed_rounded,
                      compact: true,
                    ),
                    StatCard(
                      title: 'Tankstopps',
                      value: '$_entryCount',
                      icon: Icons.local_gas_station_rounded,
                      accent: theme.colorScheme.secondary,
                      compact: true,
                    ),
                  ],
                ),
                if (_lastLog != null) ...[
                  const SizedBox(height: AppSpacing.xxl),
                  const SectionHeader(
                    title: 'Zuletzt erfasst',
                    subtitle: 'Dein jüngster Tankstopp',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  LogTile(
                    log: _lastLog!,
                    onTap: () async {
                      final changed = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              ManualEntryScreen(existingLog: _lastLog!),
                        ),
                      );
                      if (changed == true) widget.onDataChanged?.call();
                      await _loadData();
                    },
                  ),
                ],
                if (_chartLogs.length >= 2) ...[
                  const SizedBox(height: AppSpacing.xxl),
                  const SectionHeader(
                    title: 'Verbrauchstrend',
                    subtitle: 'Die letzten gültigen Messungen',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppSurfaceCard(
                    padding: const EdgeInsets.fromLTRB(12, 22, 18, 10),
                    child: SizedBox(
                      height: 210,
                      child: _ConsumptionChart(logs: _chartLogs),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<FuelLog> get _chartLogs => _recentLogs
      .where(
        (log) => log.isValidForStatistics && log.consumptionCalculated != null,
      )
      .toList(growable: false);
}

class _ConsumptionChart extends StatelessWidget {
  const _ConsumptionChart({required this.logs});

  final List<FuelLog> logs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final values = logs.map((log) => log.consumptionCalculated!).toList();
    final minValue = values.reduce((a, b) => a < b ? a : b);
    final maxValue = values.reduce((a, b) => a > b ? a : b);
    final padding = (maxValue - minValue).abs() < 0.5 ? 1.0 : 0.8;

    return LineChart(
      LineChartData(
        minY: (minValue - padding).clamp(0.0, double.infinity).toDouble(),
        maxY: maxValue + padding,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(
            color: scheme.outlineVariant,
            strokeWidth: 1,
            dashArray: [4, 5],
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 42,
              getTitlesWidget: (value, _) => Text(
                value.toStringAsFixed(1).replaceAll('.', ','),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          bottomTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
        ),
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => scheme.surfaceContainerHigh,
            getTooltipItems: (spots) => spots
                .map(
                  (spot) => LineTooltipItem(
                    '${spot.y.toStringAsFixed(1).replaceAll('.', ',')} L/100 km',
                    theme.textTheme.labelMedium!.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                )
                .toList(),
          ),
        ),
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
            dotData: FlDotData(
              show: values.length <= 8,
              getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                radius: 3.5,
                color: scheme.primary,
                strokeWidth: 2,
                strokeColor: scheme.surfaceContainer,
              ),
            ),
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

class _HomeLoading extends StatelessWidget {
  const _HomeLoading();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainer;
    return Column(
      children: List.generate(
        3,
        (index) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Container(
            height: index == 2 ? 180 : 96,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(AppRadii.large),
            ),
          ),
        ),
      ),
    );
  }
}
