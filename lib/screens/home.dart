import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import '../widgets/stat_card.dart';
import 'entry_detail.dart';
import 'manual_entry.dart';
import 'scan.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.book,
    required this.onRefresh,
    this.isActive = true,
    this.repository,
    this.onOpenSettings,
    this.onOpenImport,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;
  final bool isActive;
  final FuelLogRepository? repository;
  final FutureOr<void> Function()? onOpenSettings;
  final VoidCallback? onOpenImport;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DrivingMetric _metric = DrivingMetric.consumption;

  @override
  void initState() {
    super.initState();
    if (AppUpdater.enabled) _checkUpdate();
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

  Future<void> _open(Widget page) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (saved == true && mounted) await widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final logs = book.logs;
    final stats = book.stats;
    return LogbookPage(
      onRefresh: widget.onRefresh,
      children: [
        _DashboardHeader(book: book),
        const SizedBox(height: AppSpacing.lg),
        _EntryActions(
          scan: () => _open(
            ScanScreen(
              repository: widget.repository,
              onOpenSettings: widget.onOpenSettings,
            ),
          ),
          manual: () => _open(
            ManualEntryScreen(
              repository: widget.repository,
              onOpenSettings: widget.onOpenSettings,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        if (book.isLoading)
          const LinearProgressIndicator()
        else if (book.hasError)
          const LogbookError()
        else if (logs.isEmpty)
          AppEmptyState(
            icon: Icons.route_rounded,
            title: 'Noch kein Tankstopp',
            message:
                'Fotografiere deinen Beleg oder trage die Werte selbst ein. Ein vorhandenes Fahrtenbuch kannst du unter „Mehr“ importieren.',
            actionLabel: 'Daten & Backup öffnen',
            actionIcon: Icons.upload_file_rounded,
            onAction: widget.onOpenImport,
          )
        else ...[
          if (stats.validLogCount > 0) ...[
            DrivingSummary(
              book: book,
              recent: true,
              metric: _metric,
              onChanged: (metric) => setState(() => _metric = metric),
            ),
          ] else
            const StatusBanner(
              title: 'Noch keine Auswertung',
              message: 'Ergänze die fehlenden Werte im Verlauf.',
            ),
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(title: 'Letzter Tankstopp'),
          LogTile(
            log: logs.first,
            photos: book.photosFor(logs.first.id),
            onTap: () => _open(
              EntryDetailScreen(
                log: logs.first,
                photos: book.photosFor(logs.first.id),
                photoError: book.photoError,
                repository: widget.repository,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({required this.book});

  final Logbook book;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final logs = book.logs;
    return Row(
      children: [
        CustomPaint(
          painter: _DialMark(theme.colorScheme),
          child: SizedBox.square(
            dimension: 48,
            child: Icon(
              Icons.local_gas_station_rounded,
              size: 23,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Diesel'),
                      TextSpan(
                        text: 'Dusel',
                        style: TextStyle(color: theme.colorScheme.primary),
                      ),
                      if (!AppUpdater.enabled)
                        TextSpan(
                          text: '  Vorschau',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.secondary,
                          ),
                        ),
                    ],
                  ),
                  style: theme.textTheme.headlineLarge?.copyWith(
                    letterSpacing: -1.15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (logs.isNotEmpty)
                Text(
                  '${logs.length} ${logs.length == 1 ? 'Tankstopp' : 'Tankstopps'} seit ${formatAppDate(logs.last.date)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DialMark extends CustomPainter {
  const _DialMark(this.scheme);

  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.translate(center.dx, center.dy);
    final tick = Paint()..strokeCap = StrokeCap.round;
    for (var index = 0; index <= 18; index++) {
      final angle = math.pi * (0.735 + 1.53 * index / 18);
      final axis = Offset(math.cos(angle), math.sin(angle));
      final major = index.isEven;
      tick
        ..color = index >= 15 ? scheme.secondary : scheme.primary
        ..strokeWidth = major ? 2.7 : 1.6;
      canvas.drawLine(axis * (major ? 17 : 20), axis * 23, tick);
    }
  }

  @override
  bool shouldRepaint(_DialMark oldDelegate) => oldDelegate.scheme != scheme;
}

class _EntryActions extends StatelessWidget {
  const _EntryActions({required this.scan, required this.manual});

  final VoidCallback scan;
  final VoidCallback manual;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      FilledButton.icon(
        onPressed: scan,
        icon: const Icon(Icons.document_scanner_rounded),
        label: const Text('Scannen'),
      ),
      FilledButton.tonalIcon(
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          foregroundColor: Theme.of(context).colorScheme.onSurface,
        ),
        onPressed: manual,
        icon: const Icon(Icons.edit_note_rounded),
        label: const Text('Manuell'),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaled = MediaQuery.textScalerOf(context).scale(14);
        if (constraints.maxWidth < 21 * scaled) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.sm,
            children: buttons,
          );
        }
        return Row(
          spacing: AppSpacing.sm,
          children: [for (final button in buttons) Expanded(child: button)],
        );
      },
    );
  }
}
