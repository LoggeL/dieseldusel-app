import 'dart:async';

import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import 'entry_detail.dart';
import 'manual_entry.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.book,
    required this.onRefresh,
    this.repository,
    this.onOpenSettings,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;
  final FuelLogRepository? repository;
  final FutureOr<void> Function()? onOpenSettings;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  bool _onlyMissing = false;
  bool _onlyPhotos = false;
  String? _year;

  late _HistoryIndex _index = _HistoryIndex(widget.book);

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.book == oldWidget.book) return;
    _index = _HistoryIndex(widget.book);
    if (widget.book.stats.ignoredLogCount == 0) _onlyMissing = false;
    if (_index.withPhotos == 0) _onlyPhotos = false;
    if (!_index.years.contains(_year)) _year = null;
    if (widget.book.logs.isEmpty) _search.clear();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _filter(VoidCallback apply) {
    setState(apply);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _resetFilters() {
    _filter(() {
      _search.clear();
      _onlyMissing = false;
      _onlyPhotos = false;
      _year = null;
    });
  }

  Future<void> _openEntry([FuelLog? log]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => log == null
            ? ManualEntryScreen(
                repository: widget.repository,
                onOpenSettings: widget.onOpenSettings,
              )
            : EntryDetailScreen(
                log: log,
                photos: widget.book.photosFor(log.id),
                photoError: widget.book.photoError,
                repository: widget.repository,
              ),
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
    final logs = _index.select(
      query: _search.text.trim().toLowerCase(),
      year: _year,
      onlyPhotos: _onlyPhotos,
      onlyMissing: _onlyMissing,
    );
    final total = book.logs.length;
    final missing = book.stats.ignoredLogCount;
    final filtering =
        _onlyMissing ||
        _onlyPhotos ||
        _year != null ||
        _search.text.trim().isNotEmpty;
    return LogbookPage(
      controller: _scroll,
      onRefresh: widget.onRefresh,
      header: PageIntro(
        title: 'Verlauf',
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
          : Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => _filter(() {}),
                    decoration: InputDecoration(
                      hintText: 'Datum, Notiz, km, €',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Suche löschen',
                              onPressed: () => _filter(_search.clear),
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                ),
                if (_index.years.length > 1) ...[
                  const SizedBox(width: AppSpacing.xs),
                  PopupMenuButton<String>(
                    tooltip: 'Nach Jahr filtern',
                    initialValue: _year ?? '',
                    icon: Icon(
                      Icons.calendar_month_outlined,
                      color: _year == null
                          ? null
                          : Theme.of(context).colorScheme.primary,
                    ),
                    onSelected: (year) =>
                        _filter(() => _year = year.isEmpty ? null : year),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: '', child: Text('Alle Jahre')),
                      for (final year in _index.years)
                        PopupMenuItem(value: year, child: Text(year)),
                    ],
                  ),
                ],
              ],
            ),
      list: logs.isEmpty
          ? null
          : SliverList.separated(
              itemCount: logs.length,
              separatorBuilder: (_, _) => const Divider(),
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
                    photos: book.photosFor(log.id),
                    onTap: () => _openEntry(log),
                  ),
                );
              },
            ),
      children: [
        if (book.photoError)
          const StatusBanner(
            title: 'Fotos nicht verfügbar',
            message: 'Ziehe nach unten, um die Fotos neu zu laden.',
          ),
        if (_year != null || missing > 0 || _index.withPhotos > 0)
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              if (_year case final year?)
                InputChip(
                  label: Text(year),
                  onDeleted: () => _filter(() => _year = null),
                ),
              if (_index.withPhotos > 0)
                FilterChip(
                  selected: _onlyPhotos,
                  label: Text('Mit Fotos (${_index.withPhotos})'),
                  avatar: const Icon(Icons.photo_outlined, size: 18),
                  onSelected: (value) => _filter(() => _onlyPhotos = value),
                ),
              if (missing > 0)
                FilterChip(
                  selected: _onlyMissing,
                  label: Text('Ohne Statistik ($missing)'),
                  onSelected: (value) => _filter(() => _onlyMissing = value),
                ),
            ],
          ),
        if (book.isLoading)
          const LinearProgressIndicator()
        else if (book.hasError)
          const LogbookError()
        else if (total == 0)
          AppEmptyState(
            icon: Icons.route_rounded,
            title: 'Noch keine Tankstopps',
            message:
                'Erfasse deinen ersten Tankstopp oder importiere dein Fahrtenbuch unter „Mehr“.',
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

/// Build the localized search strings once per snapshot, on first search.
class _HistoryIndex {
  _HistoryIndex(this.book);

  final Logbook book;
  late final years = {
    for (final log in book.logs)
      if (RegExp(r'^\d{4}-').hasMatch(log.date)) log.date.substring(0, 4),
  };
  late final withPhotos = book.logs
      .where((log) => book.photosFor(log.id).isNotEmpty)
      .length;
  late final _terms = {
    for (final log in book.logs)
      log: [
        log.date,
        formatAppDate(log.date),
        log.note.toLowerCase(),
        log.totalKm,
        formatMetric(log.totalKm, 0),
        formatMetric(log.costs, 2),
        log.costs.toStringAsFixed(2),
        formatLiters(log.liters),
        formatMetric(log.tripKm, 1),
      ].join(' '),
  };

  List<FuelLog> select({
    required String query,
    required String? year,
    required bool onlyPhotos,
    required bool onlyMissing,
  }) {
    if (query.isEmpty && year == null && !onlyPhotos && !onlyMissing) {
      return book.logs;
    }
    return book.logs
        .where((log) {
          if (year != null && !log.date.startsWith(year)) return false;
          if (onlyPhotos && book.photosFor(log.id).isEmpty) return false;
          if (onlyMissing && log.isValidForStatistics) return false;
          return query.isEmpty || _terms[log]!.contains(query);
        })
        .toList(growable: false);
  }
}
