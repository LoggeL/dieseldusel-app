import 'package:flutter/material.dart';

import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import '../widgets/stat_card.dart';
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
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenImport;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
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
          manual: () => _open(ManualEntryScreen(repository: widget.repository)),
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
                'Scanne deinen Beleg oder gib die Werte von Hand ein. Ein vorhandenes Fahrtenbuch kannst du in den Einstellungen importieren.',
            actionLabel: 'Daten & Backup öffnen',
            actionIcon: Icons.upload_file_rounded,
            onAction: widget.onOpenImport,
          )
        else ...[
          if (stats.validLogCount > 0) ...[
            ConsumptionCard(book: book, recent: true),
            const SizedBox(height: AppSpacing.sm),
            TotalsGrid(stats: stats),
          ] else
            const StatusBanner(
              title: 'Noch keine Auswertung',
              message: 'Ergänze die fehlenden Werte im Fahrtenbuch.',
            ),
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(title: 'Letzter Tankstopp'),
          const SizedBox(height: AppSpacing.sm),
          LogTile(
            log: logs.first,
            imageStorage: widget.repository?.imageStorageService,
            onTap: () => _open(
              ManualEntryScreen(
                existingLog: logs.first,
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
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.primary,
            borderRadius: BorderRadius.circular(AppRadii.medium),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Icon(
              Icons.local_gas_station_rounded,
              size: 28,
              color: theme.colorScheme.onPrimary,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  AppUpdater.enabled ? 'DieselDusel' : 'DieselDusel Vorschau',
                  style: theme.textTheme.headlineLarge,
                ),
              ),
              if (logs.isNotEmpty)
                Text(
                  '${logs.length} ${logs.length == 1 ? 'Tankstopp' : 'Tankstopps'} seit ${formatAppDate(logs.last.date)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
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

class _EntryActions extends StatelessWidget {
  const _EntryActions({required this.scan, required this.manual});

  final VoidCallback scan;
  final VoidCallback manual;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      FilledButton.icon(
        onPressed: scan,
        icon: const Icon(Icons.document_scanner_outlined),
        label: const Text('Scannen'),
      ),
      OutlinedButton.icon(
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
