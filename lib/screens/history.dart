import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import 'manual_entry.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.book,
    required this.onRefresh,
    this.repository,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;
  final FuelLogRepository? repository;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final _search = TextEditingController();
  bool _onlyMissing = false;

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.book != oldWidget.book &&
        widget.book.stats.ignoredLogCount == 0) {
      _onlyMissing = false;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<FuelLog> get _filteredLogs {
    final query = _search.text.trim().toLowerCase();
    final logs = widget.book.logs;
    if (query.isEmpty && !_onlyMissing) return logs;
    return logs
        .where((log) {
          if (_onlyMissing && log.isValidForStatistics) return false;
          return query.isEmpty ||
              log.date.contains(query) ||
              formatAppDate(log.date).contains(query) ||
              log.note.toLowerCase().contains(query) ||
              log.totalKm.toString().contains(query) ||
              formatMetric(log.totalKm, 0).contains(query) ||
              formatMetric(log.costs, 2).contains(query) ||
              log.costs.toStringAsFixed(2).contains(query);
        })
        .toList(growable: false);
  }

  void _resetFilters() {
    _search.clear();
    setState(() => _onlyMissing = false);
  }

  Future<void> _openEntry([FuelLog? log]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ManualEntryScreen(existingLog: log, repository: widget.repository),
      ),
    );
    if (saved == true && mounted) await widget.onRefresh();
  }

  Future<bool> _confirmDelete(FuelLog log) async {
    final id = log.id;
    if (id == null) return false;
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
          '(${formatMetric(log.totalKm, 0)} km) und sein Foto werden dauerhaft gelöscht.',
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
    if (confirmed != true || !mounted) return false;

    final int deleted;
    try {
      deleted = await (widget.repository ?? FuelLogRepository()).deleteLog(id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Löschen nicht möglich')));
      }
      return false;
    }
    if (!mounted) return false;
    await widget.onRefresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            deleted > 0 ? 'Eintrag gelöscht' : 'Eintrag bereits entfernt',
          ),
        ),
      );
    }
    // Only the refreshed book removes the tile. The swipe must never remove
    // a second item or leave a dismissed widget mounted during an async read.
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final logs = _filteredLogs;
    final total = book.logs.length;
    final missing = book.stats.ignoredLogCount;
    final filtering = _onlyMissing || _search.text.trim().isNotEmpty;
    return LogbookPage(
      onRefresh: widget.onRefresh,
      header: PageIntro(
        title: 'Fahrtenbuch',
        subtitle: total == 0
            ? null
            : filtering
            ? '${logs.length} von $total'
            : '$total ${total == 1 ? 'Eintrag' : 'Einträge'}',
        trailing: IconButton.filled(
          onPressed: () => _openEntry(),
          tooltip: 'Eintrag hinzufügen',
          icon: const Icon(Icons.add_rounded),
        ),
      ),
      controls: total == 0
          ? null
          : TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Datum, Notiz, km oder Betrag',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Suche löschen',
                        onPressed: () => setState(_search.clear),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
      list: logs.isEmpty
          ? null
          : SliverList.separated(
              itemCount: logs.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
              itemBuilder: (_, index) {
                final log = logs[index];
                return Dismissible(
                  key: ValueKey(log.id ?? log),
                  direction: log.id == null
                      ? DismissDirection.none
                      : DismissDirection.endToStart,
                  confirmDismiss: (_) => _confirmDelete(log),
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: AppSpacing.xl),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(AppRadii.large),
                    ),
                    child: Icon(
                      Icons.delete_rounded,
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                  child: LogTile(
                    log: log,
                    imageStorage: widget.repository?.imageStorageService,
                    onTap: () => _openEntry(log),
                  ),
                );
              },
            ),
      children: [
        if (missing > 0) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              selected: _onlyMissing,
              label: Text('Ohne Statistik ($missing)'),
              avatar: const Icon(Icons.info_outline_rounded, size: 18),
              onSelected: (value) => setState(() => _onlyMissing = value),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
        if (book.isLoading)
          const LinearProgressIndicator()
        else if (book.hasError)
          const LogbookError()
        else if (total == 0)
          AppEmptyState(
            icon: Icons.route_rounded,
            title: 'Noch keine Tankstopps',
            message:
                'Erfasse deinen ersten Tankstopp oder importiere dein Fahrtenbuch in den Einstellungen.',
            actionLabel: 'Eintrag anlegen',
            onAction: () => _openEntry(),
          )
        else if (logs.isEmpty)
          AppEmptyState(
            icon: Icons.search_off_rounded,
            title: 'Keine Treffer',
            message:
                'Versuche ein anderes Datum, einen Betrag oder eine Notiz.',
            actionLabel: 'Suche zurücksetzen',
            actionIcon: Icons.clear_rounded,
            onAction: _resetFilters,
          ),
      ],
    );
  }
}
