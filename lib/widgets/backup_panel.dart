import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../services/backup_export.dart';
import '../services/fuel_log_repository.dart';
import '../services/full_backup.dart';
import '../services/import_service.dart';
import '../services/logbook_backup.dart';
import '../services/scan_preferences.dart';
import 'app_ui.dart';
import 'import_preview.dart';
import 'restore_preview.dart';

enum _Action { backup, restore, import, csv, json, share }

typedef _Notice = ({String title, String detail});

class BackupPanel extends StatefulWidget {
  const BackupPanel({
    super.key,
    required this.book,
    required this.repository,
    required this.onRefresh,
    required this.isActive,
    required this.onBusy,
  });

  final Logbook book;
  final FuelLogRepository repository;
  final Future<void> Function() onRefresh;
  final bool isActive;
  final ValueChanged<bool> onBusy;

  @override
  State<BackupPanel> createState() => _BackupPanelState();
}

class _BackupPanelState extends State<BackupPanel> {
  _Action? _busy;
  _Notice? _notice;
  DateTime? _lastBackup;
  bool _failed = false;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _readLastBackup();
  }

  Future<void> _readLastBackup() async {
    try {
      final date = await BackupExport.lastSuccessful();
      if (mounted && date != null) setState(() => _lastBackup ??= date);
    } on Exception {
      // The backup itself does not depend on settings.
    }
  }

  Future<void> _run(_Action action) async {
    if (_busy != null) return;
    widget.onBusy(true);
    setState(() {
      _busy = action;
      _notice = null;
      _failed = false;
      _applying = false;
    });
    try {
      final notice = await switch (action) {
        _Action.backup => _backup(),
        _Action.import || _Action.restore => _pick(action),
        _ => _export(action),
      };
      if (mounted) setState(() => _notice = notice);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _notice = (
          title: switch (action) {
            _Action.restore => 'Backup nicht eingespielt',
            _Action.import => 'Import fehlgeschlagen',
            _ => 'Datei nicht gespeichert',
          },
          detail: switch (error) {
            FormatException() => error.message,
            PlatformException() => error.message ?? error.code,
            FileSystemException() => error.message,
            FuelLogValidationException() => error.toString(),
            _ => 'Prüfe die Datei und den verfügbaren Speicherplatz.',
          },
        );
      });
    } finally {
      if (mounted) {
        widget.onBusy(false);
        setState(() => _busy = null);
      }
    }
  }

  Future<_Notice?> _backup() async {
    final result = await BackupExport(FullBackup(widget.repository)).save();
    if (result == null) return null;
    _lastBackup = result.date;
    return (
      title: 'Backup gespeichert',
      detail:
          '${_counts(result.summary.logCount, result.summary.imageCount)}\n${result.filename}',
    );
  }

  Future<_Notice?> _pick(_Action action) async {
    final zip = action == _Action.restore;
    final selection = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: zip
          ? const ['zip']
          : const ['csv', 'txt', 'xls', 'xlsx', 'json'],
      withData: false,
    );
    if (selection == null || selection.files.isEmpty) return null;
    try {
      if (!mounted || !widget.isActive) return null;
      final file = selection.files.single;
      final path = file.path;
      if (path == null) {
        throw const FileSystemException('Die Datei lässt sich nicht öffnen.');
      }
      return zip
          ? await _restore(file.name, File(path))
          : await _import(file.name, File(path));
    } finally {
      // Android copies picks into its own cache folder. Never touch the
      // original document, an arbitrary file path, or the image picker.
      if (Platform.isAndroid) {
        try {
          await FilePicker.clearTemporaryFiles();
        } on Exception {
          // The cache can also be reclaimed by Android.
        }
      }
    }
  }

  Future<bool> _confirm(Widget sheet) async {
    if (!mounted || !widget.isActive) return false;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => sheet,
    );
    if (!mounted || confirmed != true) return false;
    setState(() => _applying = true);
    return true;
  }

  Future<_Notice?> _restore(String filename, File file) async {
    final backup = FullBackup(widget.repository);
    final plan = await backup.preview(file);
    if (!await _confirm(RestorePreview(filename: filename, plan: plan))) {
      return null;
    }
    final result = await backup.restore(file);
    await widget.onRefresh();
    return (
      title: 'Backup eingespielt',
      detail: [
        '${_counts(result.entries.newCount, result.newImageCount)} ergänzt',
        if (result.conflictCount > 0)
          '${result.conflictCount} abweichende Fotos übersprungen',
      ].join('\n'),
    );
  }

  Future<_Notice?> _import(String filename, File file) async {
    final parsed = await const ImportService().parseFile(file);
    final plan = await widget.repository.previewImport(parsed.logs);
    if (!await _confirm(
      ImportPreview(filename: filename, parsed: parsed, plan: plan),
    )) {
      return null;
    }
    final result = await widget.repository.importLogs(parsed.logs);
    if (result.newCount > 0) await widget.onRefresh();
    return (
      title: result.newCount == 1
          ? '1 Eintrag ergänzt'
          : '${result.newCount} Einträge ergänzt',
      detail: [
        '${result.existingCount} schon vorhanden',
        if (parsed.skippedRows > 0) '${parsed.skippedRows} ungültig',
        if (result.incompleteCount > 0)
          '${result.incompleteCount} ohne Auswertung',
      ].join(' · '),
    );
  }

  Future<_Notice> _export(_Action action) async {
    final logs = await widget.repository.getAllLogs();
    if (logs.isEmpty) throw const FormatException('Das Fahrtenbuch ist leer.');
    final csv = action == _Action.csv;
    final backup = csv ? LogbookBackup.csv(logs) : LogbookBackup.json(logs);
    if (action == _Action.share) {
      await backup.share((await ScanPreferences.load()).userName);
      return (
        title: 'JSON vorbereitet',
        detail: 'Die Datei wurde an das Teilen-Menü übergeben.',
      );
    }
    await backup.saveToDownloads();
    return (title: 'In Downloads gespeichert', detail: backup.filename);
  }

  Future<void> _formats() async {
    final action = await showModalBottomSheet<_Action>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Export ohne Fotos',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'CSV und JSON enthalten alle Einträge. Für die Fotos brauchst du das ZIP-Backup.',
              ),
              const SizedBox(height: 12),
              for (final (id, icon, label) in [
                (
                  _Action.csv,
                  Icons.table_view_outlined,
                  'CSV in Downloads speichern',
                ),
                (
                  _Action.json,
                  Icons.data_object_rounded,
                  'JSON in Downloads speichern',
                ),
                (_Action.share, Icons.ios_share_rounded, 'JSON teilen'),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.pop(context, id),
                ),
            ],
          ),
        ),
      ),
    );
    if (action != null && mounted) await _run(action);
  }

  String _counts(int rows, int photos) =>
      '$rows ${rows == 1 ? 'Eintrag' : 'Einträge'} · $photos ${photos == 1 ? 'Foto' : 'Fotos'}';

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final available = _busy == null && !book.hasError && !book.isLoading;
    final canExport = available && book.logs.isNotEmpty;
    final last = _lastBackup;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSurfaceCard(
          color: Color.alphaBlend(
            scheme.primary.withValues(alpha: .05),
            scheme.surfaceContainer,
          ),
          borderColor: scheme.primary.withValues(alpha: .24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.inventory_2_outlined, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Daten & Backup',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                book.hasError
                    ? 'Fahrtenbuch nicht verfügbar'
                    : book.isLoading
                    ? 'Wird geladen'
                    : book.photoError
                    ? 'Fotos konnten nicht geladen werden'
                    : _counts(book.logs.length, book.photoCount),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                last == null
                    ? 'Noch kein ZIP-Backup erstellt'
                    : 'Zuletzt gesichert am ${DateFormat('dd.MM.yyyy, HH:mm').format(last)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.save_alt_rounded),
                onPressed: canExport && !book.photoError
                    ? () => _run(_Action.backup)
                    : null,
                label: const Text('ZIP-Backup erstellen'),
              ),
              const SizedBox(height: 10),
              Text(
                'Enthält Einträge und Originalfotos, keinen API-Key. Wähle einen privaten Speicherort für die unverschlüsselte Datei.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (_busy != null) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(switch (_busy) {
            _Action.restore || _Action.import =>
              _applying ? 'Daten werden ergänzt …' : 'Datei wird geprüft …',
            _Action.backup => 'Backup wird erstellt …',
            _ => 'Export läuft …',
          }),
        ],
        if (_notice case final notice?) ...[
          const SizedBox(height: 12),
          StatusBanner(
            title: notice.title,
            message: notice.detail,
            icon: _failed ? Icons.error_outline : Icons.check_circle_outline,
            isError: _failed,
          ),
        ],
        const SizedBox(height: 10),
        for (final (icon, label, subtitle, action) in [
          (
            Icons.restore_rounded,
            'Backup einspielen',
            'ZIP mit Fotos prüfen und ergänzen',
            _Action.restore,
          ),
          (
            Icons.playlist_add_rounded,
            'Daten importieren',
            'CSV, TXT, Excel oder JSON',
            _Action.import,
          ),
          (
            Icons.ios_share_rounded,
            'Daten exportieren',
            'CSV oder JSON ohne Fotos',
            _Action.csv,
          ),
        ])
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            title: Text(label),
            subtitle: Text(subtitle),
            leading: Icon(icon),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: action == _Action.csv
                ? (canExport ? _formats : null)
                : available
                ? () => _run(action)
                : null,
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _showFormat,
            icon: const Icon(Icons.help_outline_rounded, size: 18),
            label: const Text('Importformat ansehen'),
          ),
        ),
      ],
    );
  }

  void _showFormat() {
    final labels = FuelLog.csvHeader().split(';');
    const values = [
      '2026-03-08',
      '155923',
      '768.6',
      '59.31',
      '119.75',
      '2.019',
      '7.3',
      'Tankstelle',
    ];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Importformat',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              const Text(
                'CSV, TXT, XLS, XLSX und DieselDusel-JSON werden vor dem Import geprüft. Verwende für Textdateien UTF-8. Dezimalstellen kannst du mit Punkt oder Komma schreiben.',
              ),
              const SizedBox(height: 18),
              for (final (i, label) in labels.indexed)
                AppDataRow(label: label, value: values[i]),
            ],
          ),
        ),
      ),
    );
  }
}
