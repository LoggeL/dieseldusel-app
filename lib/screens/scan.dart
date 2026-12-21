import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/scan_session.dart';
import '../services/ai_scanner.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import 'manual_entry.dart';

extension on ScanKind {
  String get label => this == ScanKind.dashboard ? 'Cockpit' : 'Tankbeleg';
  IconData get icon => this == ScanKind.dashboard
      ? Icons.speed_rounded
      : Icons.receipt_long_rounded;
  String get description => this == ScanKind.dashboard
      ? 'Kilometerstand, Trip und Bordcomputer'
      : 'Datum, Liter, Betrag und Literpreis';
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    this.picker,
    this.scanner,
    this.repository,
    this.onOpenSettings,
  });

  final VoidCallback? onOpenSettings;
  final ImagePicker? picker;
  final AiScanner? scanner;
  final FuelLogRepository? repository;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  late final _picker = widget.picker ?? ImagePicker();
  final _session = ScanSession();
  AiScanner? _scanner;
  bool _loading = true;
  bool _busy = false;
  ScanKind? _scanning;
  String? _error;
  bool _saveImages = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final key = prefs.getString('openrouter_api_key')?.trim() ?? '';
      final model = prefs.getString('openrouter_model')?.trim() ?? '';
      _saveImages = prefs.getBool('save_scan_images') ?? false;
      _scanner = widget.scanner;
      if (_scanner == null && key.isNotEmpty) {
        _scanner = model.isEmpty
            ? AiScanner(apiKey: key)
            : AiScanner(apiKey: key, model: model);
      }
    } on Exception {
      _error = 'Die Einstellungen konnten nicht geladen werden.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<ImageSource?> _chooseSource(ScanKind kind) {
    return showModalBottomSheet<ImageSource>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.page,
          AppSpacing.xs,
          AppSpacing.page,
          AppSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: kind.label,
              subtitle: kind == ScanKind.dashboard
                  ? 'Halte die Kamera gerade und vermeide Spiegelungen.'
                  : 'Fotografiere den gesamten Beleg bei gutem Licht.',
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Kamera öffnen'),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Aus Galerie wählen'),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Das ausgewählte Foto wird zur Auswertung über OpenRouter an dein KI-Modell gesendet.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _scan(ScanKind kind) async {
    final scanner = _scanner;
    if (_busy || scanner == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final source = await _chooseSource(kind);
      if (!mounted || source == null) return;
      final XFile? image;
      try {
        image = await _picker.pickImage(
          source: source,
          requestFullMetadata: false,
        );
      } on Exception {
        if (mounted) {
          setState(
            () => _error = source == ImageSource.camera
                ? 'Die Kamera ist nicht verfügbar. Prüfe die Kameraberechtigung oder wähle ein Foto aus der Galerie.'
                : 'Das Foto ist nicht verfügbar. Wähle ein anderes Bild.',
          );
        }
        return;
      }
      if (!mounted || image == null) return;

      setState(() => _scanning = kind);
      final file = File(image.path);
      final result = await (kind == ScanKind.dashboard
          ? scanner.scanDashboard(file)
          : scanner.scanReceipt(file));
      if (!mounted) return;
      _session.accept(kind, image.path, result);
      setState(() => _scanning = null);
      if (_session.complete) await _review();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _scanError(error));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _scanning = null;
        });
      }
    }
  }

  String _scanError(Object error) => switch (error) {
    FormatException(:final message) => message,
    TimeoutException() =>
      'Der Scan hat zu lange gedauert. Versuche es erneut oder ergänze die Werte von Hand.',
    HttpException(:final message) => message,
    FileSystemException() => 'Das Foto konnte nicht gelesen werden.',
    _ =>
      'Der Scan ist fehlgeschlagen. Prüfe die Verbindung oder trage die Werte von Hand ein.',
  };

  Future<void> _review() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ManualEntryScreen(
          existingLog: _session.toDraft(),
          sourceImagePath: _session.firstImage,
          secondImagePath: _session.secondImage,
          repository: widget.repository,
        ),
      ),
    );
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Tankstopp gespeichert.')));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = _scanner != null;
    final openSettings = ready ? null : widget.onOpenSettings;
    return Scaffold(
      appBar: AppBar(title: const Text('Foto-Scan')),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.xs,
            AppSpacing.page,
            AppSpacing.xxl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading)
                    const LinearProgressIndicator()
                  else ...[
                    if (_error case final error?) ...[
                      StatusBanner(
                        title: 'Scan nicht abgeschlossen',
                        message: error,
                        icon: Icons.error_outline_rounded,
                        isError: true,
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (!ready && _error == null)
                      const StatusBanner(
                        title: 'Fotoscan einrichten',
                        message:
                            'Hinterlege deinen OpenRouter-API-Key in den Einstellungen. Du kannst den Tankstopp auch von Hand erfassen.',
                        icon: Icons.key_rounded,
                      ),
                    if (ready) ...[
                      SectionHeader(
                        title: _session.isEmpty
                            ? 'Was möchtest du scannen?'
                            : _session.complete
                            ? 'Beide Fotos erfasst'
                            : 'Zweites Foto ergänzen?',
                        subtitle: _session.isEmpty
                            ? 'Du kannst mit einem beliebigen Foto beginnen.'
                            : 'Du kannst alle Werte vor dem Speichern korrigieren.',
                      ),
                      const SizedBox(height: AppSpacing.md),
                      for (final kind in ScanKind.values) ...[
                        if (kind == _scanning)
                          _Progress(kind: kind)
                        else if (_session.has(kind))
                          _Readings(
                            kind: kind,
                            session: _session,
                            onRetry: _busy ? null : () => _scan(kind),
                          )
                        else
                          AbsorbPointer(
                            absorbing: _busy,
                            child: ActionCard(
                              title: kind.label,
                              subtitle: kind.description,
                              icon: kind.icon,
                              primary:
                                  !_session.isEmpty ||
                                  kind == ScanKind.dashboard,
                              onTap: () => _scan(kind),
                            ),
                          ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    if (openSettings != null) ...[
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(context);
                          openSettings();
                        },
                        icon: const Icon(Icons.settings_outlined),
                        label: const Text('Einstellungen öffnen'),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                    ],
                    if (!_session.isEmpty || (!ready && openSettings == null))
                      FilledButton.icon(
                        onPressed: _busy ? null : _review,
                        icon: const Icon(Icons.edit_note_rounded),
                        label: Text(
                          _session.isEmpty
                              ? 'Manuell erfassen'
                              : _session.complete
                              ? 'Werte prüfen'
                              : 'Ohne zweites Foto weiter',
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _review,
                        icon: const Icon(Icons.edit_note_rounded),
                        label: const Text('Manuell erfassen'),
                      ),
                    if (ready) ...[
                      const SizedBox(height: AppSpacing.lg),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 18,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              'OpenRouter leitet die ausgewählten Fotos zur Auswertung an dein KI-Modell weiter. '
                              '${_saveImages ? "Das erste Foto bleibt am Eintrag gespeichert." : "Die Fotos werden nicht am Eintrag gespeichert."}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.kind});
  final ScanKind kind;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: AppSurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${kind.label} wird gelesen …',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.md),
            const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

class _Readings extends StatelessWidget {
  const _Readings({
    required this.kind,
    required this.session,
    required this.onRetry,
  });
  final ScanKind kind;
  final ScanSession session;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSurfaceCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: theme.colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(kind.label, style: theme.textTheme.titleMedium),
              ),
              IconButton(
                tooltip: '${kind.label} neu scannen',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: onRetry,
              ),
            ],
          ),
          const Divider(),
          if (kind == ScanKind.receipt && session.date != null)
            AppDataRow(label: 'Datum', value: formatAppDate(session.date)),
          for (final field in ScanSession.fields(kind))
            if (session.value(field) case final value?)
              AppDataRow(
                label: field.label,
                value: '${value.toString().replaceAll('.', ',')} ${field.unit}',
              ),
        ],
      ),
    );
  }
}
