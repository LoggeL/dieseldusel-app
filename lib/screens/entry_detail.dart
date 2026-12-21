import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../models/scan_photo.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/liquid.dart';
import '../widgets/log_tile.dart';
import '../widgets/motion.dart';
import '../widgets/photo_viewer.dart';
import 'manual_entry.dart';

/// Asks before deleting. Returns the number of deleted rows, or null when the
/// stop has been kept or could not be deleted.
Future<int?> confirmDeleteLog(
  BuildContext context,
  FuelLog log,
  FuelLogRepository? repository,
) async {
  final id = log.id;
  if (id == null) return null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      icon: Icon(
        Icons.delete_outline_rounded,
        color: Theme.of(context).colorScheme.error,
      ),
      title: const Text('Eintrag löschen?'),
      content: Text(
        'Der Tankstopp vom ${formatAppDate(log.date)} '
        '(${formatMetric(log.totalKm, 0)} km) wird mit allen zugehörigen Fotos dauerhaft gelöscht.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Behalten'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Löschen'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return null;
  try {
    return await (repository ?? FuelLogRepository()).deleteLog(id);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Löschen nicht möglich')));
    }
    return null;
  }
}

void showDeleted(BuildContext context, int count) {
  HapticFeedback.mediumImpact();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        count > 0 ? 'Eintrag gelöscht' : 'Eintrag bereits entfernt',
      ),
    ),
  );
}

/// One stop in full. With a [book] it is compared with the owner's average
/// and its neighbours are a swipe away. Pops with true after a change.
class EntryDetailScreen extends StatefulWidget {
  const EntryDetailScreen({
    super.key,
    required this.log,
    required this.photos,
    this.photoError = false,
    this.repository,
    this.book,
  });

  final FuelLog log;
  final List<ScanPhoto> photos;
  final bool photoError;
  final FuelLogRepository? repository;
  final Logbook? book;

  @override
  State<EntryDetailScreen> createState() => _EntryDetailScreenState();
}

class _EntryDetailScreenState extends State<EntryDetailScreen> {
  /// Oldest first, so later stops are to the right.
  late final List<FuelLog> _logs = _timeline();
  late int _index = _logs.indexWhere(_isInitial);
  late final int _opened = _index;
  late final _pages = PageController(initialPage: _index);
  late final _BookScale _scale = _BookScale(widget.book);

  bool _isInitial(FuelLog log) =>
      identical(log, widget.log) || (log.id != null && log.id == widget.log.id);

  List<FuelLog> _timeline() {
    final logs = widget.book?.logs ?? const <FuelLog>[];
    return logs.any(_isInitial)
        ? logs.reversed.toList(growable: false)
        : [widget.log];
  }

  FuelLog get _log => _logs[_index];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _edit() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ManualEntryScreen(
          existingLog: _log,
          repository: widget.repository,
          book: widget.book,
        ),
      ),
    );
    if (saved == true && mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final deleted = await confirmDeleteLog(context, _log, widget.repository);
    if (deleted == null || !mounted) return;
    showDeleted(context, deleted);
    Navigator.pop(context, true);
  }

  void _moveTo(int index) {
    if (AppMotion.reduced(context)) return _pages.jumpToPage(index);
    _pages.animateToPage(
      index,
      duration: AppMotion.slow,
      curve: AppMotion.move,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('Tankstopp')),
        actions: [
          if (_log.id != null) ...[
            IconButton(
              tooltip: 'Löschen',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _delete,
            ),
            IconButton(
              tooltip: 'Bearbeiten',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _edit,
            ),
          ],
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: _logs.length == 1,
        child: PageView.builder(
          controller: _pages,
          itemCount: _logs.length,
          onPageChanged: (index) {
            HapticFeedback.selectionClick();
            setState(() => _index = index);
          },
          itemBuilder: (_, index) {
            final log = _logs[index];
            final initial = _isInitial(log);
            return _StopPage(
              key: ValueKey(log.id ?? log),
              log: log,
              photos: initial
                  ? widget.photos
                  : widget.book?.photosFor(log.id) ?? const [],
              photoError: widget.photoError,
              scale: _scale,
              // Neighbours must be complete while they are dragged in.
              reveal: index == _opened,
            );
          },
        ),
      ),
      bottomNavigationBar: _logs.length == 1
          ? null
          : _Neighbours(
              previous: _index > 0 ? _logs[_index - 1] : null,
              next: _index < _logs.length - 1 ? _logs[_index + 1] : null,
              onPrevious: () => _moveTo(_index - 1),
              onNext: () => _moveTo(_index + 1),
            ),
    );
  }
}

/// Everything a stop is measured against.
class _BookScale {
  _BookScale(Logbook? book)
    : tankSize = tankSizeOf(book?.logs ?? const []),
      average = book == null || book.stats.validLogCount < 2
          ? null
          : book.stats.averageConsumption,
      readings = [...?book?.validLogs.map((log) => log.consumptionCalculated!)]
        ..sort();

  final double tankSize;
  final double? average;

  /// Consumption of every valid stop, ascending.
  final List<double> readings;
}

class _StopPage extends StatelessWidget {
  const _StopPage({
    super.key,
    required this.log,
    required this.photos,
    required this.photoError,
    required this.scale,
    required this.reveal,
  });

  final FuelLog log;
  final List<ScanPhoto> photos;
  final bool photoError;
  final _BookScale scale;
  final bool reveal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = log.note.trim();
    final sections = [
      if (!log.isValidForStatistics)
        const StatusBanner(
          title: 'Ohne Statistik',
          message:
              'Ergänze die fehlenden Angaben, damit die Fahrt in die Auswertung einfließt.',
        ),
      if (note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: SelectableText(note, style: theme.textTheme.bodyLarge),
        ),
      if (log.consumptionCalculated case final consumption?)
        _ConsumptionCard(log: log, consumption: consumption, scale: scale),
      _Figures(log: log),
      if (photos.isNotEmpty)
        _Photos(photos: photos)
      else if (photoError)
        const StatusBanner(
          title: 'Fotos nicht verfügbar',
          message: 'Das Fotoverzeichnis ist gerade nicht lesbar.',
        ),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xxs,
        AppSpacing.md,
        AppSpacing.xxl,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Tank(log: log, tankSize: scale.tankSize),
              for (final (index, section) in sections.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.lg),
                  child: reveal
                      ? Reveal(index: index + 2, child: section)
                      : section,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The fuel of this stop, on the scale of the largest fill in the book.
class _Tank extends StatelessWidget {
  const _Tank({required this.log, required this.tankSize});

  /// Leaves room for the moving surface above a record fill.
  static const _headroom = 0.9;

  final FuelLog log;
  final double tankSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = scheme.onSurface;
    final date = tryParseAppDate(log.date);
    final caption = theme.textTheme.bodyLarge?.copyWith(color: ink);
    return LiquidTank(
      level: (log.liters / tankSize).clamp(0, 1) * _headroom,
      borderRadius: BorderRadius.circular(AppRadii.hero),
      child: CustomPaint(
        painter: _GaugeMarks(color: ink, headroom: _headroom),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 336),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  date == null
                      ? formatAppDate(log.date)
                      : '${germanWeekdays[date.weekday - 1]}, ${formatLongDate(log.date)}',
                  style: theme.textTheme.titleMedium?.copyWith(color: ink),
                ),
                const SizedBox(height: AppSpacing.xxl),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (log.liters > 0)
                      _Figure(
                        value: log.liters,
                        digits: _literDigits(log.liters),
                        unit: 'L',
                        size: 118,
                        color: ink,
                      )
                    else
                      Text(
                        'Menge fehlt',
                        style: theme.textTheme.headlineLarge?.copyWith(
                          color: ink,
                        ),
                      ),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: AppSpacing.xxs,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        if (log.costs > 0)
                          Text(
                            '${formatMetric(log.costs, 2)} €',
                            style: AppNumerals.style(36, color: ink),
                          )
                        else
                          Text('Kosten fehlen', style: caption),
                        Text(
                          log.euroPerLiter > 0
                              ? '${formatMetric(log.euroPerLiter, 3)} €/L'
                              : 'Literpreis fehlt',
                          style: caption,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Pumps show two decimals, some receipts three.
  static int _literDigits(double liters) {
    final thousandths = (liters * 1000).round();
    return thousandths % 10 == 0 ? 2 : 3;
  }
}

/// Quarter marks along the right edge, like the glass of a real gauge.
class _GaugeMarks extends CustomPainter {
  const _GaugeMarks({required this.color, required this.headroom});

  final Color color;
  final double headroom;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.6)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var quarter = 1; quarter <= 4; quarter++) {
      final y = size.height * (1 - headroom * quarter / 4);
      canvas.drawLine(
        Offset(size.width - (quarter.isEven ? 18 : 10), y),
        Offset(size.width, y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_GaugeMarks old) =>
      old.color != color || old.headroom != headroom;
}

/// A large value with its small unit on the same baseline.
class _Figure extends StatelessWidget {
  const _Figure({
    required this.value,
    required this.digits,
    required this.unit,
    required this.size,
    required this.color,
  });

  final double value;
  final int digits;
  final String unit;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          CountingNumber(
            value,
            digits: digits,
            fromZero: true,
            style: AppNumerals.style(size, color: color, height: 0.9),
          ),
          SizedBox(width: size * 0.07),
          Text(
            unit,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: color,
              fontSize: math.max(15, size * 0.24),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConsumptionCard extends StatelessWidget {
  const _ConsumptionCard({
    required this.log,
    required this.consumption,
    required this.scale,
  });

  final FuelLog log;
  final double consumption;
  final _BookScale scale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final average = log.isValidForStatistics ? scale.average : null;
    final delta = average == null
        ? null
        : ConsumptionDelta(consumption, average);
    final computer = log.consumptionBordcomputer;
    return AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Verbrauch', style: muted),
          const SizedBox(height: AppSpacing.xs),
          _Figure(
            value: consumption,
            digits: 2,
            unit: 'L/100 km',
            size: 60,
            color: scheme.onSurface,
          ),
          if (delta != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(delta.icon, size: 20, color: delta.color(scheme)),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(switch (delta.tenths) {
                    0 => 'Genau dein Schnitt',
                    < 0 => '${delta.amount} unter deinem Schnitt',
                    _ => '${delta.amount} über deinem Schnitt',
                  }, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            if (scale.readings.length >= 5) ...[
              const SizedBox(height: AppSpacing.lg),
              _Distribution(
                readings: scale.readings,
                value: consumption,
                average: average!,
                color: delta.color(scheme),
              ),
            ],
          ],
          if (computer != null && computer > 0) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(_computerText(computer), style: muted),
          ],
        ],
      ),
    );
  }

  String _computerText(double computer) {
    final tenths = ((computer - consumption) * 10).round();
    final shown = formatMetric(computer, 1);
    if (tenths == 0) return 'Bordcomputer zeigte dasselbe: $shown';
    final amount = formatMetric(tenths.abs() / 10, 1);
    return 'Bordcomputer zeigte $amount ${tenths < 0 ? 'weniger' : 'mehr'}: $shown';
  }
}

/// Every stop of the book as a faint mark, this one as a drop among them.
class _Distribution extends StatelessWidget {
  const _Distribution({
    required this.readings,
    required this.value,
    required this.average,
    required this.color,
  });

  final List<double> readings;
  final double value;
  final double average;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // A single typo from years ago must not squeeze all other marks.
    final last = readings.length - 1;
    var low = math.min(readings[(last * 0.03).round()], average);
    var high = math.max(readings[(last * 0.97).round()], average);
    if (high - low < 0.2) {
      low -= 0.1;
      high += 0.1;
    }
    double position(double reading) =>
        ((reading - low) / (high - low)).clamp(0, 1).toDouble();
    final positions = [for (final reading in readings) position(reading)];
    return Semantics(
      label:
          'Dein Verbrauch reicht von ${formatMetric(low, 1)} bis '
          '${formatMetric(high, 1)}, im Schnitt ${formatMetric(average, 1)} '
          'Liter auf 100 Kilometer',
      excludeSemantics: true,
      child: Column(
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: position(average), end: position(value)),
            duration: AppMotion.of(context, AppMotion.count),
            curve: AppMotion.enter,
            builder: (_, marker, _) => CustomPaint(
              size: const Size(double.infinity, 34),
              painter: _DistributionPainter(
                readings: positions,
                average: position(average),
                marker: marker,
                markColor: scheme.onSurfaceVariant,
                averageColor: scheme.onSurface,
                color: color,
                surface: scheme.surfaceContainer,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Row(
            children: [
              Text(formatMetric(low, 1), style: label),
              Expanded(
                child: Text(
                  'Schnitt ${formatMetric(average, 1)}',
                  textAlign: TextAlign.center,
                  style: label,
                ),
              ),
              Text(formatMetric(high, 1), style: label),
            ],
          ),
        ],
      ),
    );
  }
}

class _DistributionPainter extends CustomPainter {
  const _DistributionPainter({
    required this.readings,
    required this.average,
    required this.marker,
    required this.markColor,
    required this.averageColor,
    required this.color,
    required this.surface,
  });

  final List<double> readings;
  final double average;
  final double marker;
  final Color markColor;
  final Color averageColor;
  final Color color;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 9.0;
    double x(double position) => inset + position * (size.width - 2 * inset);
    final middle = size.height / 2;
    final marks = Paint()
      ..color = markColor.withValues(alpha: 0.3)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final reading in readings) {
      canvas.drawLine(
        Offset(x(reading), middle - 7),
        Offset(x(reading), middle + 7),
        marks,
      );
    }
    canvas
      ..drawLine(
        Offset(x(average), 2),
        Offset(x(average), size.height - 2),
        Paint()
          ..color = averageColor
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      )
      ..drawCircle(Offset(x(marker), middle), 11, Paint()..color = surface)
      ..drawCircle(Offset(x(marker), middle), 8, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DistributionPainter old) =>
      old.marker != marker ||
      old.color != color ||
      old.surface != surface ||
      old.average != average;
}

class _Figures extends StatelessWidget {
  const _Figures({required this.log});

  final FuelLog log;

  @override
  Widget build(BuildContext context) {
    final computer = log.consumptionBordcomputer ?? 0;
    return AppSurfaceCard(
      child: Column(
        children: [
          // Otherwise compared with the calculated consumption.
          if (log.consumptionCalculated == null && computer > 0)
            AppDataRow(
              label: 'Bordcomputer',
              value: '${formatMetric(computer, 1)} L/100 km',
            ),
          AppDataRow(
            label: 'Strecke',
            value: log.tripKm > 0
                ? '${formatMetric(log.tripKm, 1)} km'
                : 'Fehlt',
          ),
          if (log.costs > 0 && log.tripKm > 0)
            AppDataRow(
              label: 'Kosten je 100 km',
              value: '${formatMetric(log.costs / log.tripKm * 100, 2)} €',
            ),
          AppDataRow(
            label: 'Kilometerstand',
            value: log.totalKm > 0
                ? '${formatMetric(log.totalKm, 0)} km'
                : 'Fehlt',
          ),
        ],
      ),
    );
  }
}

class _Photos extends StatelessWidget {
  const _Photos({required this.photos});

  final List<ScanPhoto> photos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = photos.length == 1 || constraints.maxWidth < 280
            ? 1
            : 2;
        final width =
            (constraints.maxWidth - (columns - 1) * AppSpacing.xs) / columns;
        return Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.md,
          children: [
            for (final (index, photo) in photos.indexed)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: math.min(width * (columns == 1 ? 1 : 4 / 3), 460),
                      width: width,
                      child: PhotoThumbnail(
                        photo: photo,
                        radius: AppRadii.large,
                        cacheWidth: 900,
                        onTap: () => showPhotoViewer(
                          context,
                          photos,
                          initialIndex: index,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xxs,
                      ),
                      child: Text(
                        photo.kind.label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The stops before and after this one, within reach of the thumb.
class _Neighbours extends StatelessWidget {
  const _Neighbours({
    required this.previous,
    required this.next,
    required this.onPrevious,
    required this.onNext,
  });

  final FuelLog? previous;
  final FuelLog? next;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  static String _shortDate(FuelLog log) {
    final date = tryParseAppDate(log.date);
    if (date == null) return formatAppDate(log.date);
    final month = germanMonths[date.month - 1];
    return '${date.day}. ${month.length > 4 ? '${month.substring(0, 3)}.' : month}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextButton.styleFrom(
      foregroundColor: scheme.onSurface,
      minimumSize: const Size(48, 52),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    );
    Widget label(FuelLog log) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(_shortDate(log), maxLines: 1, softWrap: false),
    );
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xxs,
          ),
          child: Row(
            children: [
              Expanded(
                child: previous == null
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: Alignment.centerLeft,
                        heightFactor: 1,
                        child: Tooltip(
                          message: 'Voriger Stopp',
                          child: TextButton.icon(
                            style: style,
                            onPressed: onPrevious,
                            icon: const Icon(Icons.arrow_back_rounded),
                            label: label(previous!),
                          ),
                        ),
                      ),
              ),
              Expanded(
                child: next == null
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: Alignment.centerRight,
                        heightFactor: 1,
                        child: Tooltip(
                          message: 'Nächster Stopp',
                          child: TextButton.icon(
                            style: style,
                            onPressed: onNext,
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(Icons.arrow_forward_rounded),
                            label: label(next!),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
