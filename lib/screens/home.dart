import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/fuel_log.dart';
import '../models/fuel_log_statistics.dart';
import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../services/remote/remote_backup.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/liquid.dart';
import '../widgets/log_tile.dart';
import '../widgets/motion.dart';
import '../widgets/remote_status.dart';
import '../widgets/stat_card.dart';
import 'entry_detail.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.book,
    required this.onRefresh,
    this.onChanged,
    this.isActive = true,
    this.repository,
    this.remote,
    this.onOpenSettings,
    this.onOpenImport,
    this.onOpenRemote,
    this.onOpenHistory,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;

  /// After an edit made from here. Falls back to [onRefresh].
  final Future<void> Function()? onChanged;
  final bool isActive;
  final FuelLogRepository? repository;
  final RemoteBackupService? remote;
  final FutureOr<void> Function()? onOpenSettings;
  final VoidCallback? onOpenImport;
  final VoidCallback? onOpenRemote;
  final VoidCallback? onOpenHistory;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scroll = ScrollController();
  final _liquid = LiquidController();
  DrivingMetric _metric = DrivingMetric.consumption;
  FuelLog? _scrubbed;

  @override
  void initState() {
    super.initState();
    if (AppUpdater.enabled) _checkUpdate();
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) _liquid.nudge(-0.7);
    if (widget.book != oldWidget.book) _scrubbed = null;
  }

  @override
  void dispose() {
    _liquid.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _checkUpdate() async {
    final result = await AppUpdater.checkForUpdate();
    bool visible() =>
        mounted && widget.isActive && ModalRoute.of(context)?.isCurrent == true;
    if (!mounted || !visible()) return;
    if (result.status == UpdateCheckStatus.updateAvailable &&
        result.update != null) {
      await AppUpdater.showUpdateDialog(
        context,
        result.update!,
        canShow: visible,
      );
    }
  }

  void _choose(DrivingMetric metric) {
    if (metric == _metric) return;
    final forward = metric.index > _metric.index;
    setState(() {
      _metric = metric;
      _scrubbed = null;
    });
    _liquid.nudge(forward ? -0.9 : 0.9);
  }

  void _swipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 250) return;
    final next = _metric.index + (velocity < 0 ? 1 : -1);
    if (next < 0 || next >= DrivingMetric.values.length) return;
    HapticFeedback.selectionClick();
    _choose(DrivingMetric.values[next]);
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final valid = book.validLogs;
    return Scaffold(
      body: _StatusBarVeil(
        controller: _scroll,
        child: RefreshIndicator(
          edgeOffset: MediaQuery.paddingOf(context).top,
          onRefresh: widget.onRefresh,
          child: CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (valid.isNotEmpty)
                SliverToBoxAdapter(child: _hero(context, valid))
              else
                SliverToBoxAdapter(
                  child: _PlainHeader(remote: _remoteButton()),
                ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.page,
                ),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _content(context),
                      ),
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: NavigationClearance()),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _remoteButton([Color? color]) {
    final remote = widget.remote;
    if (remote == null || widget.onOpenRemote == null) return null;
    return RemoteStatusButton(
      remote: remote,
      onPressed: widget.onOpenRemote!,
      color: color,
    );
  }

  Widget _hero(BuildContext context, List<FuelLog> valid) {
    final shown = _scrubbed ?? valid.first;
    final gauge = _Gauge.of(valid, _metric, widget.book.stats);
    final value = _metric.reading(shown);
    final media = MediaQuery.of(context);
    final scale = media.textScaler.scale(16) / 16;
    final height =
        (media.size.height * 0.46).clamp(330.0, 460.0) +
        (scale - 1).clamp(0, 1.2) * 90;
    return Semantics(
      container: true,
      child: GestureDetector(
        onHorizontalDragEnd: _swipe,
        child: SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              LiquidTank(
                level: gauge.level(value),
                controller: _liquid,
                waveHeight: 13,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(AppRadii.hero),
                ),
                child: _HeroReadout(
                  log: shown,
                  scrubbing: _scrubbed != null,
                  metric: _metric,
                  value: value,
                  gauge: gauge,
                ),
              ),
              if (_remoteButton() case final button?)
                Positioned(
                  top: media.padding.top + AppSpacing.xxs,
                  right: AppSpacing.sm,
                  child: button,
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final book = widget.book;
    final valid = book.validLogs;
    if (book.isLoading) return const [LinearProgressIndicator()];
    if (book.hasError) return const [LogbookError()];
    if (book.logs.isEmpty) {
      return [
        Reveal(
          child: _FirstStart(
            onImport: widget.onOpenImport,
            onRemote: widget.onOpenRemote,
          ),
        ),
      ];
    }
    final recent = valid.take(12).toList().reversed.toList();
    final latest = book.logs.first;
    return [
      const SizedBox(height: AppSpacing.lg),
      if (valid.isEmpty)
        const StatusBanner(
          title: 'Noch keine Auswertung',
          message: 'Ergänze die fehlenden Werte im Verlauf.',
        )
      else ...[
        MetricSwitch(metric: _metric, onChanged: _choose),
        if (recent.length > 1) ...[
          const SizedBox(height: AppSpacing.lg),
          Reveal(
            index: 1,
            child: TrendChart(
              logs: recent,
              metric: _metric,
              height: 150,
              // The gauge above already names the overall average.
              showAverage: false,
              onScrub: (log) => setState(() => _scrubbed = log),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xxl),
        Reveal(index: 2, child: _YearSoFar(book: book)),
      ],
      const SizedBox(height: AppSpacing.xxl),
      SectionHeader(
        title: 'Letzter Tankstopp',
        action: widget.onOpenHistory == null || book.logs.length < 2
            ? null
            : TextButton(
                onPressed: widget.onOpenHistory,
                child: Text('Alle ${book.logs.length}'),
              ),
      ),
      const SizedBox(height: AppSpacing.xs),
      Reveal(
        index: 3,
        child: MorphOpen<bool>(
          closedColor: Theme.of(context).cardTheme.color!,
          onClosed: (changed) {
            if (changed == true) (widget.onChanged ?? widget.onRefresh)();
          },
          openBuilder: (_) => EntryDetailScreen(
            log: latest,
            photos: book.photosFor(latest.id),
            photoError: book.photoError,
            repository: widget.repository,
            book: book,
          ),
          closedBuilder: (context, open) => LogTile(
            log: latest,
            photos: book.photosFor(latest.id),
            tankSize: tankSizeOf(book.logs),
            onTap: open,
          ),
        ),
      ),
      if (_Rhythm.of(valid) case final rhythm?) ...[
        const SizedBox(height: AppSpacing.md),
        Text(
          rhythm.sentence,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      if (widget.remote case final remote? when widget.onOpenRemote != null)
        RemoteNudge(remote: remote, onSetUp: widget.onOpenRemote!),
    ];
  }
}

/// The tank fills the screen up to its upper edge. Once it moves, this keeps
/// clock and battery readable above whatever passes below them.
class _StatusBarVeil extends StatelessWidget {
  const _StatusBarVeil({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      child,
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: MediaQuery.paddingOf(context).top,
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, child) => Opacity(
              opacity: controller.hasClients
                  ? (controller.offset / 32).clamp(0.0, 1.0)
                  : 0,
              child: child,
            ),
            child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
          ),
        ),
      ),
    ],
  );
}

/// Maps readings to a fuel level. The usual range of the user's own stops
/// spans the glass, single outliers simply touch its ends.
class _Gauge {
  const _Gauge(this.low, this.high, this.average);

  factory _Gauge.of(
    List<FuelLog> logs,
    DrivingMetric metric,
    FuelLogStatistics stats,
  ) {
    final sorted = logs.map(metric.reading).toList()..sort();
    final average = metric.average(stats);
    double at(double share) => sorted[((sorted.length - 1) * share).round()];
    var low = math.min(at(0.05), average);
    var high = math.max(at(0.95), average);
    if (high - low < average * 0.04) {
      low = average * 0.9;
      high = average * 1.1;
    }
    return _Gauge(low, high, average);
  }

  static const _bottom = 0.2;
  static const _top = 0.72;

  final double low;
  final double high;
  final double average;

  double level(double value) =>
      _bottom +
      (_top - _bottom) * ((value - low) / (high - low)).clamp(0.0, 1.0);
}

class _HeroReadout extends StatelessWidget {
  const _HeroReadout({
    required this.log,
    required this.scrubbing,
    required this.metric,
    required this.value,
    required this.gauge,
  });

  final FuelLog log;
  final bool scrubbing;
  final DrivingMetric metric;
  final double value;
  final _Gauge gauge;

  String get _comparison {
    final scale = math.pow(10, metric.digits);
    final delta =
        ((value * scale).round() - (gauge.average * scale).round()) / scale;
    final average = formatMetric(gauge.average, metric.digits);
    if (delta == 0) return 'Genau dein Schnitt';
    return '${formatMetric(delta.abs(), metric.digits)} '
        '${delta < 0 ? 'unter' : 'über'} deinem Schnitt von $average';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final padding = MediaQuery.paddingOf(context);
    final soft = theme.textTheme.titleMedium?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    return CustomPaint(
      painter: _GaugeScale(
        gauge: gauge,
        digits: metric.digits,
        color: scheme.onSurface,
        style: theme.textTheme.labelSmall!.copyWith(color: scheme.onSurface),
        scaler: MediaQuery.textScalerOf(context),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.xl,
          padding.top + AppSpacing.sm,
          64,
          AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'DieselDusel',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: -0.6,
              ),
            ),
            const Spacer(),
            Text(
              scrubbing ? formatAppDate(log.date) : 'Letzte Füllung',
              style: soft,
              maxLines: 1,
            ),
            Flexible(
              flex: 6,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: CountingNumber(
                  value,
                  digits: metric.digits,
                  duration: scrubbing ? AppMotion.quick : AppMotion.count,
                  style: AppNumerals.style(
                    148,
                    color: scheme.onSurface,
                    height: 1.08,
                  ),
                ),
              ),
            ),
            Text(metric.unit, style: soft),
            const SizedBox(height: AppSpacing.xs),
            Text(
              _comparison,
              maxLines: 2,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Graduation at the right edge of the glass: usual range and own average.
class _GaugeScale extends CustomPainter {
  const _GaugeScale({
    required this.gauge,
    required this.digits,
    required this.color,
    required this.style,
    required this.scaler,
  });

  final _Gauge gauge;
  final int digits;
  final Color color;
  final TextStyle style;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    double y(double value) => size.height * (1 - gauge.level(value));
    final right = size.width - 18;
    final line = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round;
    const steps = 12;
    final top = y(gauge.high);
    final bottom = y(gauge.low);
    for (var i = 0; i <= steps; i++) {
      final dy = top + (bottom - top) * i / steps;
      final major = i % 6 == 0;
      line.strokeWidth = major ? 2.4 : 1.2;
      canvas.drawLine(
        Offset(right - (major ? 16 : 8), dy),
        Offset(right, dy),
        line,
      );
    }
    final small = math.min(scaler.scale(11), 15.0);
    void label(String text, double dy, {bool bold = false}) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: AppNumerals.style(bold ? small + 5 : small + 3, color: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(right - 24 - painter.width, dy - painter.height / 2),
      );
      painter.dispose();
    }

    label(formatMetric(gauge.high, digits), top);
    label(formatMetric(gauge.low, digits), bottom);
  }

  @override
  bool shouldRepaint(_GaugeScale old) =>
      old.gauge.low != gauge.low ||
      old.gauge.high != gauge.high ||
      old.color != color ||
      old.digits != digits ||
      old.scaler != scaler;
}

class _PlainHeader extends StatelessWidget {
  const _PlainHeader({this.remote});

  final Widget? remote;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          AppSpacing.sm,
          AppSpacing.sm,
          AppSpacing.md,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'DieselDusel',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
              ),
            ),
            ?remote,
          ],
        ),
      ),
    );
  }
}

/// First launch without data. Bringing an old logbook along is as prominent
/// as starting a new one, which lives in the centre of the bottom bar.
class _FirstStart extends StatelessWidget {
  const _FirstStart({this.onImport, this.onRemote});

  final VoidCallback? onImport;
  final VoidCallback? onRemote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(
          height: 190,
          child: LiquidTank(
            level: 0.34,
            waveHeight: 14,
            borderRadius: BorderRadius.all(Radius.circular(AppRadii.hero)),
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        Text('Noch kein Tankstopp', style: theme.textTheme.headlineLarge),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Erfasse deine erste Füllung mit dem Zapfsäulen-Knopf oder bring dein altes Fahrtenbuch mit.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        if (onImport != null)
          FilledButton.icon(
            onPressed: onImport,
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('Aus Datei übernehmen'),
          ),
        if (onRemote != null) ...[
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: onRemote,
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('Vom Server wiederherstellen'),
          ),
        ],
      ],
    );
  }
}

/// The running year, compared with the same stretch of the previous one.
class _YearSoFar extends StatelessWidget {
  const _YearSoFar({required this.book});

  final Logbook book;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final latest = book.validLogs.first.date.trim();
    final year = latest.substring(0, 4);
    final now = DateTime.now();
    final running = year == '${now.year}';
    final stats = book.years[year]!;
    final before = '${int.parse(year) - 1}';
    final cutoff = running ? now.toIso8601String().substring(4, 10) : '-12-31';
    final previous = FuelLogStatistics.fromLogs(
      book.validLogs.where((log) {
        final date = log.date.trim();
        return date.startsWith(before) &&
            date.substring(4).compareTo(cutoff) <= 0;
      }),
    );
    // Only a logbook that already covered last January allows a comparison.
    final comparable =
        previous.validLogCount > 0 &&
        book.validLogs.last.date.compareTo('$before-01-31') <= 0;
    final delta = (stats.totalCosts - previous.totalCosts).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title: running ? '$year bisher' : year),
        const SizedBox(height: AppSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final figures = [
              _Figure(stats.totalCosts, '€', 'Kosten'),
              _Figure(stats.totalKm, 'km', 'Strecke'),
              _Figure(stats.totalLiters, 'L', 'Getankt'),
            ];
            if (constraints.maxWidth <
                290 * MediaQuery.textScalerOf(context).scale(1)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.md,
                children: figures,
              );
            }
            return Row(
              spacing: AppSpacing.md,
              children: [for (final f in figures) Expanded(child: f)],
            );
          },
        ),
        if (comparable) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            delta == 0
                ? 'Genauso viel wie $before${running ? ' um diese Zeit' : ''}.'
                : '${formatMetric(delta.abs(), 0)} € ${delta < 0 ? 'weniger' : 'mehr'} als $before${running ? ' um diese Zeit' : ''}.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.value, this.unit, this.label);

  final double value;
  final String unit;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                CountingNumber(
                  value,
                  digits: 0,
                  fromZero: true,
                  style: theme.textTheme.displaySmall,
                ),
                const SizedBox(width: 4),
                Text(unit, style: theme.textTheme.titleMedium),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Typical distance between stops, from the last ten with distinct dates.
class _Rhythm {
  const _Rhythm(this.days, this.km);

  final int days;
  final int km;

  String get sentence =>
      'Du tankst etwa alle $days Tage, nach rund ${formatMetric(km, 0)} km.';

  static _Rhythm? of(List<FuelLog> valid) {
    final recent = valid.take(11).toList();
    if (recent.length < 4) return null;
    final gaps = <int>[];
    for (var i = 0; i < recent.length - 1; i++) {
      final newer = tryParseAppDate(recent[i].date)!;
      final older = tryParseAppDate(recent[i + 1].date)!;
      gaps.add((newer.difference(older).inHours / 24).round());
    }
    final trips = [for (final log in recent) log.tripKm]..sort();
    gaps.sort();
    final days = gaps[gaps.length ~/ 2];
    if (days < 2) return null;
    return _Rhythm(days, (trips[trips.length ~/ 2] / 10).round() * 10);
  }
}
