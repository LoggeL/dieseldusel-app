import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/scan_photo.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import 'app_ui.dart';
import 'photo_viewer.dart';

const germanMonths = [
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

const germanWeekdays = [
  'Montag',
  'Dienstag',
  'Mittwoch',
  'Donnerstag',
  'Freitag',
  'Samstag',
  'Sonntag',
];

/// "9. Dezember 2026". Unreadable legacy dates are shown as stored.
String formatLongDate(String raw) {
  final date = tryParseAppDate(raw);
  return date == null
      ? formatAppDate(raw)
      : '${date.day}. ${germanMonths[date.month - 1]} ${date.year}';
}

/// The scale for callers without a logbook.
const defaultTankSize = 80.0;

/// The size of the owner's tank, judged by the fills. In a longer book the
/// largest twentieth is left out: a canister or a typo there would make every
/// other tank look half empty.
double tankSizeOf(Iterable<FuelLog> logs) {
  final fills = [
    for (final log in logs)
      if (log.liters > 0) log.liters,
  ]..sort();
  if (fills.isEmpty) return defaultTankSize;
  return fills[((fills.length - 1) * (fills.length < 20 ? 1 : 0.95)).floor()];
}

/// How a stop compares with the owner's average, rounded as displayed.
class ConsumptionDelta {
  ConsumptionDelta(double value, double average)
    : tenths = ((value - average) * 10).round();

  final int tenths;

  String get amount => formatMetric(tenths.abs() / 10, 1);
  String get label => switch (tenths) {
    0 => 'im Schnitt',
    < 0 => '$amount unter Schnitt',
    _ => '$amount über Schnitt',
  };
  String get shortLabel => label.replaceFirst('Schnitt', 'Ø');
  IconData get icon => switch (tenths) {
    0 => Icons.drag_handle_rounded,
    < 0 => Icons.south_east_rounded,
    _ => Icons.north_east_rounded,
  };

  /// Cool for less fuel, warm for more, in both themes.
  Color color(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    return switch (tenths) {
      0 => scheme.onSurfaceVariant,
      < 0 => dark ? scheme.secondary : scheme.primary,
      _ => dark ? scheme.primary : scheme.secondary,
    };
  }
}

/// One stop at a glance. Everything else belongs to the detail page.
///
/// The photo index comes from the same refresh as the row. Scrolling does
/// not query the filesystem for entries without an image.
class LogTile extends StatelessWidget {
  const LogTile({
    super.key,
    required this.log,
    this.onTap,
    this.photos = const [],
    this.averageConsumption,
    this.tankSize,
    this.showMonth = true,
    this.padding = const EdgeInsets.all(AppSpacing.md),
  });

  final FuelLog log;
  final VoidCallback? onTap;
  final List<ScanPhoto> photos;

  /// Enables the comparison below the consumption.
  final double? averageConsumption;

  /// Litres that fill the small gauge, usually the largest fill in the book.
  final double? tankSize;

  /// Rows below a month heading only need the weekday.
  final bool showMonth;
  final EdgeInsetsGeometry padding;

  static const _figure = 30.0;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: LayoutBuilder(
            builder: (context, constraints) => _content(
              context,
              constraints.maxWidth,
              MediaQuery.textScalerOf(context).scale(16) / 16,
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, double width, double scale) {
    final note = log.note.trim();
    final dateWidth = 36 * scale;
    const gaugeWidth = 12 + AppSpacing.sm;
    final reading = width - dateWidth - gaugeWidth - 92 * scale;
    final gauge = _TankGauge(
      level: log.liters / math.max(tankSize ?? defaultTankSize, 1),
    );
    final caption = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final noteText = note.isEmpty
        ? null
        : Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: caption,
          );
    final thumbnail = photos.isEmpty ? null : _TilePhoto(photos: photos);

    // Large type or a very small phone: stack instead of squeezing.
    if (reading < 112 * scale) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _date(context, caption)),
              if (thumbnail != null) ...[
                thumbnail,
                const SizedBox(width: AppSpacing.sm),
              ],
              gauge,
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          _consumption(context, caption),
          const SizedBox(height: AppSpacing.xs),
          _amount(context, caption, CrossAxisAlignment.start),
          if (noteText != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            noteText,
          ],
        ],
      );
    }

    // Beside a photo, narrow phones get the short form of the comparison.
    final beside = reading - _TilePhoto.size - AppSpacing.xs;
    final photoInline = beside >= 82 * scale;
    final short = thumbnail != null && photoInline && beside < 112 * scale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(width: dateWidth, child: _date(context, caption)),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: _consumption(context, caption, short: short)),
            if (thumbnail != null && photoInline) ...[
              const SizedBox(width: AppSpacing.xs),
              thumbnail,
            ],
            const SizedBox(width: AppSpacing.xs),
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: 64 * scale,
                maxWidth: 84 * scale,
              ),
              child: _amount(context, caption, CrossAxisAlignment.end),
            ),
            const SizedBox(width: AppSpacing.sm),
            gauge,
          ],
        ),
        if (noteText != null || (thumbnail != null && !photoInline))
          Padding(
            padding: EdgeInsets.only(
              left: dateWidth + AppSpacing.sm,
              top: AppSpacing.xs,
            ),
            child: Row(
              children: [
                if (thumbnail != null && !photoInline) ...[
                  thumbnail,
                  const SizedBox(width: AppSpacing.sm),
                ],
                if (noteText != null) Expanded(child: noteText),
              ],
            ),
          ),
      ],
    );
  }

  Widget _date(BuildContext context, TextStyle? caption) {
    final date = tryParseAppDate(log.date);
    if (date == null) return Text(formatAppDate(log.date), style: caption);
    final label = showMonth
        ? germanMonths[date.month - 1].substring(0, 3)
        : germanWeekdays[date.weekday - 1].substring(0, 2);
    return Semantics(
      label: '${germanWeekdays[date.weekday - 1]}, ${formatLongDate(log.date)}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${date.day}',
            style: AppNumerals.style(
              _figure,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(label, style: caption, maxLines: 1, softWrap: false),
          if (showMonth)
            Text('${date.year}', style: caption, maxLines: 1, softWrap: false),
        ],
      ),
    );
  }

  Widget _consumption(
    BuildContext context,
    TextStyle? caption, {
    bool short = false,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final value = log.consumptionCalculated;
    final average = averageConsumption;
    final delta =
        value != null &&
            log.isValidForStatistics &&
            average != null &&
            average > 0
        ? ConsumptionDelta(value, average)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (value != null)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomLeft,
            child: Text.rich(
              TextSpan(
                text: '${formatMetric(value, 1)} ',
                children: [TextSpan(text: 'L/100 km', style: caption)],
              ),
              style: AppNumerals.style(_figure, color: scheme.onSurface),
              strutStyle: _strut,
            ),
          )
        else
          Text(
            log.liters <= 0 ? 'Menge fehlt' : 'Strecke fehlt',
            style: theme.textTheme.titleMedium,
          ),
        const SizedBox(height: AppSpacing.xxs),
        if (!log.isValidForStatistics)
          _Hint(
            icon: Icons.info_outline_rounded,
            color: scheme.secondary,
            text: 'Ohne Statistik',
            style: caption,
          )
        else if (delta != null)
          _Hint(
            icon: delta.icon,
            color: delta.color(scheme),
            text: short ? delta.shortLabel : delta.label,
            semanticsLabel: delta.label,
            style: caption,
          )
        else
          Text('${formatMetric(log.tripKm, 0)} km', style: caption),
      ],
    );
  }

  Widget _amount(
    BuildContext context,
    TextStyle? caption,
    CrossAxisAlignment alignment,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: alignment,
      children: [
        if (log.costs > 0)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${formatMetric(log.costs, 2)} €',
              style: AppNumerals.style(21, color: scheme.onSurface),
              strutStyle: _strut,
            ),
          )
        else
          Text(
            'Kosten fehlen',
            textAlign: alignment == CrossAxisAlignment.end
                ? TextAlign.end
                : TextAlign.start,
            style: caption,
          ),
        if (log.liters > 0) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text('${formatMetric(log.liters, 1)} L', style: caption),
        ],
      ],
    );
  }

  /// Puts figures of different sizes on one baseline.
  static const _strut = StrutStyle(
    fontFamily: AppNumerals.family,
    fontWeight: FontWeight.w700,
    fontSize: _figure,
    height: 1,
    forceStrutHeight: true,
  );
}

class _Hint extends StatelessWidget {
  const _Hint({
    required this.icon,
    required this.color,
    required this.text,
    required this.style,
    this.semanticsLabel,
  });

  final IconData icon;
  final Color color;
  final String text;
  final String? semanticsLabel;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            text,
            semanticsLabel: semanticsLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}

class _TilePhoto extends StatelessWidget {
  const _TilePhoto({required this.photos});

  static const size = 48.0;
  final List<ScanPhoto> photos;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: photos.length == 1
          ? 'Foto öffnen'
          : '${photos.length} Fotos öffnen',
      child: GestureDetector(
        onTap: () => showPhotoViewer(context, photos),
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              PhotoThumbnail(photo: photos.first, cacheWidth: 160),
              if (photos.length > 1)
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: ExcludeSemantics(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.inverseSurface,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          '${photos.length}',
                          textScaler: TextScaler.noScaling,
                          style: AppNumerals.style(
                            13,
                            color: scheme.onInverseSurface,
                          ),
                        ),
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

/// A still picture of the tank. Rows must not run simulations while scrolling.
class _TankGauge extends StatelessWidget {
  const _TankGauge({required this.level});

  final double level;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(12, 46),
      painter: _TankGaugePainter(
        level.clamp(0, 1).toDouble(),
        Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
    );
  }
}

class _TankGaugePainter extends CustomPainter {
  const _TankGaugePainter(this.level, this.track);

  final double level;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(bounds, const Radius.circular(5)))
      ..drawRect(bounds, Paint()..color = track);
    if (level > 0) {
      final fuel = Rect.fromLTRB(
        0,
        size.height * (1 - level),
        size.width,
        size.height,
      );
      canvas
        ..drawRect(
          fuel,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [AppColors.fuelTop, AppColors.fuelBottom],
            ).createShader(fuel),
        )
        ..drawRect(
          Rect.fromLTWH(0, fuel.top, size.width, 2),
          Paint()..color = AppColors.fuelSurface,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TankGaugePainter old) =>
      old.level != level || old.track != track;
}
