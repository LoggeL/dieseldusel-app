import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../models/fuel_entry.dart';
import '../theme/app_theme.dart';
import 'app_ui.dart';
import 'liquid.dart';

const _months = [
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

/// "14. Juli", with the year only when it is not [reference]'s year.
String formatDay(DateTime date, {DateTime? reference}) {
  final year = (reference ?? DateTime.now()).year;
  final day = '${date.day}. ${_months[date.month - 1]}';
  return date.year == year ? day : '$day ${date.year}';
}

/// "0,4 unter deinem Schnitt"
String describeDifference(double difference) {
  final amount = difference.abs();
  if (amount < 0.05) return 'Genau dein Schnitt';
  return '${formatMetric(amount, 1)} '
      '${difference < 0 ? 'unter' : 'über'} deinem Schnitt';
}

/// "Sparsamste Fahrt seit März", or null when there is nothing to report.
String? describeRecord(StopVerdict verdict, {required DateTime date}) {
  if (verdict.isFirst) return 'Dein erster Tankstopp';
  final difference = verdict.difference;
  if (!verdict.isRecord || difference == null) return null;
  final title = difference < 0 ? 'Sparsamste Fahrt' : 'Durstigste Fahrt';
  final since = verdict.since;
  if (since == null) return '$title bisher';
  if (since.year == date.year && since.month == date.month) {
    return '$title seit dem ${since.day}. ${_months[since.month - 1]}';
  }
  final month = _months[since.month - 1];
  return '$title seit $month${since.year == date.year ? '' : ' ${since.year}'}';
}

/// Shown once the database has the entry. It grows out of the form's own
/// tank, fills up and leaves by itself. A tap leaves early.
class SavedCelebration extends StatefulWidget {
  const SavedCelebration({
    super.key,
    required this.verdict,
    required this.date,
    required this.onDone,
    this.startHeight = 0,
    this.startLevel = 0,
  });

  final StopVerdict verdict;
  final DateTime date;
  final VoidCallback onDone;
  final double startHeight;
  final double startLevel;

  static const duration = Duration(milliseconds: 1500);

  @override
  State<SavedCelebration> createState() => _SavedCelebrationState();
}

class _SavedCelebrationState extends State<SavedCelebration>
    with SingleTickerProviderStateMixin {
  // The clock is an animation rather than a timer and also runs with reduced
  // motion, where it merely holds the still picture long enough to read.
  late final _clock = AnimationController(
    vsync: this,
    duration: SavedCelebration.duration,
    animationBehavior: AnimationBehavior.preserve,
  );
  late double _level = widget.startLevel;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _clock
      ..addStatusListener((status) {
        if (status.isCompleted) _finish();
      })
      ..forward();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _level = 0.9);
    });
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = AppMotion.reduced(context);
    final difference = widget.verdict.difference;
    final comparison = difference == null
        ? null
        : describeDifference(difference);
    final record = describeRecord(widget.verdict, date: widget.date);
    final number = formatMetric(widget.verdict.consumption, 1);
    return Semantics(
      container: true,
      liveRegion: true,
      label: [
        'Gespeichert',
        '$number Liter auf 100 Kilometer',
        ?comparison,
        ?record,
      ].join('. '),
      onTap: _finish,
      onTapHint: 'weiter',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: LayoutBuilder(
          builder: (context, constraints) => AnimatedBuilder(
            animation: _clock,
            builder: (context, _) {
              final t = reduced ? 1.0 : _clock.value;
              final open = const Interval(
                0,
                0.3,
                curve: AppMotion.move,
              ).transform(t);
              final full = constraints.maxHeight;
              return Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: double.infinity,
                  height: lerpDouble(widget.startHeight, full, open),
                  child: Material(
                    type: MaterialType.transparency,
                    child: LiquidTank(
                      level: _level,
                      fillFromEmpty: false,
                      waveHeight: 16,
                      borderRadius: BorderRadius.vertical(
                        bottom: Radius.circular(AppRadii.hero * (1 - open)),
                      ),
                      // The text keeps its final place while the tank grows.
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: full,
                        maxHeight: full,
                        child: _message(
                          scheme.onSurface,
                          t,
                          comparison,
                          record,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _message(Color ink, double t, String? comparison, String? record) {
    final text = Theme.of(context).textTheme;
    // Alpha instead of Opacity: the tank recolours these pixels itself.
    Color fade(double from) => ink.withValues(
      alpha: Interval(from, from + 0.18, curve: Curves.easeOut).transform(t),
    );
    final count = const Interval(
      0.12,
      0.56,
      curve: AppMotion.enter,
    ).transform(t);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Gespeichert',
                style: text.titleLarge?.copyWith(color: fade(0.1)),
              ),
              const SizedBox(height: AppSpacing.xs),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatMetric(widget.verdict.consumption * count, 1),
                    maxLines: 1,
                    style: AppNumerals.style(188, color: fade(0.1)),
                  ),
                ),
              ),
              // Clears the comma, which hangs below the digits.
              const SizedBox(height: AppSpacing.sm),
              Text(
                'L/100 km',
                style: text.titleLarge?.copyWith(color: fade(0.1)),
              ),
              if (comparison != null) ...[
                const SizedBox(height: AppSpacing.xxl),
                Text(
                  comparison,
                  textAlign: TextAlign.center,
                  style: text.headlineMedium?.copyWith(color: fade(0.24)),
                ),
              ],
              if (record != null) ...[
                SizedBox(
                  height: comparison == null ? AppSpacing.xxl : AppSpacing.xs,
                ),
                Text(
                  record,
                  textAlign: TextAlign.center,
                  style: text.titleMedium?.copyWith(color: fade(0.32)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
