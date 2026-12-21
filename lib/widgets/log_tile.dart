import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/scan_photo.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import 'app_ui.dart';
import 'photo_viewer.dart';

/// The photo index comes from the same refresh as the row. Scrolling does
/// not query the filesystem for entries without an image.
class LogTile extends StatelessWidget {
  const LogTile({
    super.key,
    required this.log,
    this.onTap,
    this.photos = const [],
  });

  final FuelLog log;
  final VoidCallback? onTap;
  final List<ScanPhoto> photos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final consumption = log.consumptionCalculated;
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.medium),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (photos.isNotEmpty) ...[
                    Semantics(
                      button: true,
                      label: photos.length == 1
                          ? 'Foto öffnen'
                          : '${photos.length} Fotos öffnen',
                      child: GestureDetector(
                        onTap: () => showPhotoViewer(context, photos),
                        child: SizedBox.square(
                          dimension: 52,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PhotoThumbnail(
                                photo: photos.first,
                                cacheWidth: 160,
                              ),
                              if (photos.length > 1)
                                const Align(
                                  alignment: Alignment.bottomRight,
                                  child: CircleAvatar(
                                    radius: 11,
                                    backgroundColor: Colors.black87,
                                    child: Icon(
                                      Icons.collections_outlined,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final narrow =
                            constraints.maxWidth <
                            MediaQuery.textScalerOf(context).scale(13) * 15;
                        final date = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              formatAppDate(log.date),
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(
                              log.totalKm > 0
                                  ? '${formatMetric(log.totalKm, 0)} km'
                                  : 'Kilometerstand fehlt',
                              style: detail,
                            ),
                          ],
                        );
                        final amount = Column(
                          crossAxisAlignment: narrow
                              ? CrossAxisAlignment.start
                              : CrossAxisAlignment.end,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                log.costs > 0
                                    ? '${formatMetric(log.costs, 2)} €'
                                    : 'Kosten fehlen',
                                style: log.costs > 0
                                    ? theme.textTheme.titleLarge
                                    : detail,
                              ),
                            ),
                            Text(
                              log.euroPerLiter > 0
                                  ? '${formatMetric(log.euroPerLiter, 3)} €/L'
                                  : 'Literpreis fehlt',
                              style: log.euroPerLiter > 0
                                  ? detail
                                  : detail?.copyWith(color: scheme.secondary),
                            ),
                          ],
                        );
                        if (narrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: AppSpacing.xs,
                            children: [date, amount],
                          );
                        }
                        return Row(
                          spacing: AppSpacing.xs,
                          children: [
                            Expanded(child: date),
                            Expanded(child: amount),
                          ],
                        );
                      },
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.onSurfaceVariant,
                      size: 19,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.xs,
                children: [
                  _Reading(
                    icon: Icons.route_rounded,
                    value: log.tripKm > 0
                        ? '${formatMetric(log.tripKm, 1)} km'
                        : 'Strecke fehlt',
                  ),
                  _Reading(
                    icon: Icons.local_gas_station_outlined,
                    value: log.liters > 0
                        ? '${formatLiters(log.liters)} L'
                        : 'Menge fehlt',
                  ),
                  if (consumption != null)
                    _Reading(
                      icon: Icons.speed_rounded,
                      value: '${formatMetric(consumption, 1)} L/100 km',
                      accent: scheme.primary,
                    ),
                  if (!log.isValidForStatistics)
                    _Reading(
                      icon: Icons.info_outline_rounded,
                      value: 'Ohne Statistik',
                      accent: scheme.secondary,
                    ),
                ],
              ),
              if (log.note.trim().isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  log.note.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: detail,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({required this.icon, required this.value, this.accent});

  final IconData icon;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = accent ?? theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: AppSpacing.xxs),
        Flexible(
          child: Text(
            value,
            style: theme.textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
