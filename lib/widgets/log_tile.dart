import 'dart:io';

import 'package:flutter/material.dart';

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
  });

  final FuelLog log;
  final VoidCallback? onTap;
  final bool compact;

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
    if (oldWidget.log.id != widget.log.id) {
      _imageFile = null;
      _loadImage();
    }
  }

  Future<void> _loadImage() async {
    final id = widget.log.id;
    if (id == null) {
      if (mounted) setState(() => _imageFile = null);
      return;
    }
    final file = await ImageStorageService().getImage(id);
    if (mounted && widget.log.id == id) {
      setState(() => _imageFile = file);
    }
  }

  String _decimal(double value, int digits) {
    return value.toStringAsFixed(digits).replaceAll('.', ',');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final log = widget.log;
    final consumption = log.consumptionCalculated;

    return AppSurfaceCard(
      onTap: widget.onTap,
      padding: EdgeInsets.all(widget.compact ? AppSpacing.md : AppSpacing.lg),
      semanticLabel:
          '${formatAppDate(log.date)}, ${_decimal(log.costs, 2)} Euro, '
          '${_decimal(log.tripKm, 1)} Kilometer',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _LogImage(file: _imageFile, compact: widget.compact),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        formatAppDate(log.date),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (widget.onTap != null)
                      Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  '${_decimal(log.costs, 2)} €',
                  style:
                      (widget.compact
                              ? theme.textTheme.titleLarge
                              : theme.textTheme.headlineSmall)
                          ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _InlineMetric(
                      icon: Icons.route_rounded,
                      value: '${_decimal(log.tripKm, 1)} km',
                    ),
                    _InlineMetric(
                      icon: Icons.local_gas_station_rounded,
                      value: '${_decimal(log.liters, 1)} L',
                    ),
                    if (consumption != null)
                      _InlineMetric(
                        icon: Icons.speed_rounded,
                        value: '${_decimal(consumption, 1)} L/100 km',
                        accent: scheme.primary,
                      ),
                  ],
                ),
                if (log.note.trim().isNotEmpty && !widget.compact) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    log.note.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LogImage extends StatelessWidget {
  const _LogImage({required this.file, required this.compact});

  final File? file;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = compact ? 48.0 : 58.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.medium),
      child: SizedBox(
        width: size,
        height: size,
        child: file != null
            ? Image.file(file!, fit: BoxFit.cover)
            : ColoredBox(
                color: scheme.secondaryContainer,
                child: Icon(
                  Icons.local_gas_station_rounded,
                  color: scheme.secondary,
                  size: compact ? 24 : 29,
                ),
              ),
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
        Text(
          value,
          style: theme.textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
