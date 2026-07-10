import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import 'manual_entry.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.revision = 0, this.onDataChanged});

  final int revision;
  final VoidCallback? onDataChanged;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final _repository = FuelLogRepository();
  final _searchController = TextEditingController();
  List<FuelLog> _logs = const [];
  bool _isLoading = true;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _loadLogs();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLogs() async {
    try {
      final logs = await _repository.getAllLogs();
      if (!mounted) return;
      setState(() {
        _logs = logs;
        _error = null;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Das Fahrtenbuch konnte nicht geladen werden.';
        _isLoading = false;
      });
    }
  }

  List<FuelLog> get _filteredLogs {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _logs;
    return _logs
        .where((log) {
          return log.date.toLowerCase().contains(query) ||
              log.note.toLowerCase().contains(query) ||
              log.totalKm.toString().contains(query) ||
              log.costs.toStringAsFixed(2).replaceAll('.', ',').contains(query);
        })
        .toList(growable: false);
  }

  Future<void> _openEntry([FuelLog? log]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ManualEntryScreen(existingLog: log)),
    );
    if (changed == true) {
      widget.onDataChanged?.call();
      await _loadLogs();
    }
  }

  Future<bool> _confirmDelete(FuelLog log) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            icon: Icon(
              Icons.delete_outline_rounded,
              color: Theme.of(dialogContext).colorScheme.error,
            ),
            title: const Text('Eintrag löschen?'),
            content: const Text(
              'Der Tankstopp und sein gespeichertes Foto werden dauerhaft entfernt.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Behalten'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                  foregroundColor: Theme.of(dialogContext).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Löschen'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _deleteLog(FuelLog log) async {
    final index = _logs.indexWhere((entry) => entry.id == log.id);
    if (index < 0 || log.id == null) return;

    setState(() => _logs = List.of(_logs)..removeAt(index));
    try {
      await _repository.deleteLog(log.id!);
      widget.onDataChanged?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Eintrag gelöscht')));
    } catch (_) {
      if (!mounted) return;
      final restored = List<FuelLog>.of(_logs);
      restored.insert(index.clamp(0, restored.length).toInt(), log);
      setState(() => _logs = restored);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Löschen nicht möglich')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleLogs = _filteredLogs;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.lg,
                AppSpacing.page,
                AppSpacing.md,
              ),
              child: PageIntro(
                eyebrow: 'Alle Tankstopps',
                title: 'Fahrtenbuch',
                subtitle: _logs.isEmpty
                    ? 'Noch keine Einträge gespeichert'
                    : '${_logs.length} ${_logs.length == 1 ? "Eintrag" : "Einträge"}',
                trailing: IconButton.filled(
                  onPressed: () => _openEntry(),
                  tooltip: 'Eintrag hinzufügen',
                  icon: const Icon(Icons.add_rounded),
                ),
              ),
            ),
            if (_logs.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.page,
                  0,
                  AppSpacing.page,
                  AppSpacing.md,
                ),
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'Datum, Notiz oder Kilometer suchen',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Suche löschen',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadLogs,
                child: _buildContent(visibleLogs),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(List<FuelLog> visibleLogs) {
    if (_isLoading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 240),
          Center(child: CircularProgressIndicator()),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpacing.page),
        children: [
          StatusBanner(
            title: 'Fahrtenbuch nicht verfügbar',
            message: _error!,
            isError: true,
            icon: Icons.sync_problem_rounded,
          ),
        ],
      );
    }
    if (_logs.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.58,
            child: AppEmptyState(
              icon: Icons.route_rounded,
              title: 'Dein Fahrtenbuch ist leer',
              message:
                  'Erfasse den ersten Tankstopp und behalte Kosten und Verbrauch dauerhaft im Blick.',
              actionLabel: 'Ersten Eintrag anlegen',
              onAction: () => _openEntry(),
            ),
          ),
        ],
      );
    }
    if (visibleLogs.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: 420,
            child: AppEmptyState(
              icon: Icons.search_off_rounded,
              title: 'Nichts gefunden',
              message: 'Versuche einen anderen Suchbegriff.',
              actionLabel: 'Suche zurücksetzen',
              onAction: () {
                _searchController.clear();
                setState(() => _query = '');
              },
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.page,
        0,
        AppSpacing.page,
        AppSpacing.xxl,
      ),
      itemCount: visibleLogs.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final log = visibleLogs[index];
        return Dismissible(
          key: ValueKey('log-${log.id}'),
          direction: DismissDirection.endToStart,
          confirmDismiss: (_) => _confirmDelete(log),
          onDismissed: (_) => _deleteLog(log),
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
          child: LogTile(log: log, onTap: () => _openEntry(log)),
        );
      },
    );
  }
}
