import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/fuel_log.dart';
import '../services/image_storage_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import 'app_ui.dart';

class LogTile extends StatefulWidget {
  const LogTile({
    super.key,
    required this.log,
    this.onTap,
    this.compact = false,
    this.imageStorage,
  });

  final FuelLog log;
  final VoidCallback? onTap;
  final bool compact;
  final ImageStorageService? imageStorage;

  @override
  State<LogTile> createState() => _LogTileState();
}

class _LogTileState extends State<LogTile> {
  File? _imageFile;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void didUpdateWidget(covariant LogTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.log.id != widget.log.id ||
        oldWidget.imageStorage != widget.imageStorage) {
      _imageFile = null;
      _loadImage();
    }
  }

  Future<void> _loadImage() async {
    final id = widget.log.id;
    if (id == null) return;
    try {
      final file = await (widget.imageStorage ?? ImageStorageService())
          .getImage(id);
      if (mounted && widget.log.id == id && file != null) {
        setState(() => _imageFile = file);
      }
    } on FileSystemException {
      // The associated image is optional. The entry stays readable.
    } on PlatformException {
      // Android may temporarily deny access to the documents directory.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final log = widget.log;
    final consumption = log.consumptionCalculated;
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return AppSurfaceCard(
      onTap: widget.onTap,
      padding: EdgeInsets.all(widget.compact ? AppSpacing.sm : AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_imageFile case final file?) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.small),
                  child: Image.file(
                    file,
                    fit: BoxFit.cover,
                    cacheWidth: 144,
                    width: 44,
                    height: 44,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatAppDate(log.date),
                      style: theme.textTheme.titleMedium,
                    ),
                    Text('${formatMetric(log.totalKm, 0)} km', style: detail),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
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
                      textAlign: TextAlign.end,
                      style: log.euroPerLiter > 0
                          ? detail
                          : detail?.copyWith(color: scheme.secondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              _InlineMetric(
                icon: Icons.route_rounded,
                value: log.tripKm > 0
                    ? '${formatMetric(log.tripKm, 1)} km'
                    : 'Strecke fehlt',
              ),
              _InlineMetric(
                icon: Icons.local_gas_station_rounded,
                value: log.liters > 0
                    ? '${formatMetric(log.liters, 3).replaceFirst(RegExp(r'0$'), '')} L'
                    : 'Menge fehlt',
              ),
              if (consumption != null)
                _InlineMetric(
                  icon: Icons.speed_rounded,
                  value: '${formatMetric(consumption, 1)} L/100 km',
                  accent: scheme.primary,
                ),
              if (!log.isValidForStatistics)
                _InlineMetric(
                  icon: Icons.info_outline_rounded,
                  value: 'Ohne Statistik',
                  accent: scheme.secondary,
                ),
            ],
          ),
          if (log.note.trim().isNotEmpty && !widget.compact) ...[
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
    );
  }
}

class _InlineMetric extends StatelessWidget {
  const _InlineMetric({required this.icon, required this.value, this.accent});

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
