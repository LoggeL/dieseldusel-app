import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/scan_photo.dart';
import '../models/scan_session.dart';
import '../services/ai_scanner.dart';
import '../services/image_storage_service.dart';
import '../theme/app_theme.dart';
import '../services/scan_preferences.dart';
import 'photo_viewer.dart';

/// The picker and AI are independent. Selecting a file adds a local preview
/// first. Recognition is optional and cannot be a prerequisite for saving.
class EntryPhotos extends StatefulWidget {
  const EntryPhotos({
    super.key,
    required this.session,
    required this.storage,
    required this.onChanged,
    required this.startWithPhotos,
    this.picker,
    this.scanner,
    this.onOpenSettings,
  });

  final ScanSession session;
  final ImageStorageService storage;
  final ValueChanged<bool> onChanged;
  final bool startWithPhotos;
  final ImagePicker? picker;
  final AiScanner? scanner;
  final FutureOr<void> Function()? onOpenSettings;

  @override
  State<EntryPhotos> createState() => _EntryPhotosState();
}

class _EntryPhotosState extends State<EntryPhotos> {
  late final _picker = widget.picker ?? ImagePicker();
  ScanSession get _session => widget.session;
  AiScanner? _scanner;
  bool _loading = true;
  bool _storageUnavailable = false;
  bool _busy = false;
  String? _notice;
  final _reading = <ScanPhoto>{};
  final _failures = <ScanPhoto, String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await ScanPreferences.load();
      if (!mounted) return;
      if (!_session.hasPending) {
        _session.keepPhotos = prefs.keepPhotos;
      }
      _scanner = widget.scanner ?? prefs.scanner;
    } on Exception {
      if (!_session.hasPending) _session.keepPhotos = false;
      _notice =
          'Voreinstellungen nicht verfügbar. Wähle selbst, ob du neue Fotos behalten möchtest.';
    }
    if (_session.entry.initial?.id case final id?) {
      try {
        final saved = await widget.storage.getImages(id);
        if (!mounted) return;
        _session.loadStored(saved);
      } on Exception {
        _storageUnavailable = true;
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _openSettings() async {
    if (_busy || _session.hasPending || widget.onOpenSettings == null) return;
    _setBusy(true);
    try {
      await widget.onOpenSettings!();
      if (mounted) await _load();
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<void> _add(PhotoKind kind) async {
    if (_busy || _session.isStored(kind)) return;
    FocusScope.of(context).unfocus();
    final selection =
        await showModalBottomSheet<({ImageSource source, bool read})>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          builder: (context) => _SourceSheet(
            kind: kind,
            canRead: _scanner != null && !_session.entry.isEditing,
            autoRead: widget.startWithPhotos,
          ),
        );
    if (!mounted || selection == null) return;
    _setBusy(true);
    try {
      final image = await _picker.pickImage(
        source: selection.source,
        requestFullMetadata: false,
      );
      if (!mounted || image == null) return;
      _notice = null;
      final photo = ScanPhoto(kind, image.path);
      _session.attach(photo);
      // Release the picker immediately. A second capture need not wait for
      // recognition, and the user may keep typing during both requests.
      if (selection.read) unawaited(_read(photo));
    } on Exception {
      if (!mounted) return;
      _notice = selection.source == ImageSource.camera
          ? 'Kamera nicht verfügbar. Prüfe die Berechtigung oder wähle ein Foto aus der Galerie.'
          : 'Foto nicht verfügbar. Wähle ein anderes Bild.';
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  void _setBusy(bool value) {
    setState(() => _busy = value);
    _notify();
  }

  void _notify() => widget.onChanged(_busy || _reading.isNotEmpty);

  Future<void> _read(ScanPhoto photo) async {
    final scanner = _scanner;
    if (scanner == null || _reading.contains(photo)) return;
    setState(() {
      _reading.add(photo);
      _failures.remove(photo);
    });
    _notify();
    try {
      final file = File(photo.path);
      final result = photo.kind == PhotoKind.dashboard
          ? await scanner.scanDashboard(file)
          : await scanner.scanReceipt(file);
      if (mounted && _reading.contains(photo)) _session.read(photo, result);
    } catch (error) {
      if (!mounted || !_reading.contains(photo)) return;
      _failures[photo] = switch (error) {
        FormatException(:final message) => message,
        TimeoutException() => 'Der Scan hat zu lange gedauert.',
        HttpException(:final message) => message,
        _ => 'Der Scan ist fehlgeschlagen.',
      };
    } finally {
      if (mounted && _reading.contains(photo)) {
        setState(() => _reading.remove(photo));
        _notify();
      }
    }
  }

  void _remove(ScanPhoto photo) {
    setState(() {
      _session.detach(photo.kind);
      _reading.remove(photo);
      _failures.remove(photo);
    });
    _notify();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_loading) return const LinearProgressIndicator();
    if (_storageUnavailable) {
      return Text(
        'Fotos können gerade nicht geladen werden. Die gespeicherten Bilder bleiben erhalten.',
        style: theme.textTheme.bodySmall?.copyWith(color: scheme.secondary),
      );
    }
    final photos = _session.photos;
    final kinds = [
      if (_session.isStored(PhotoKind.legacy)) PhotoKind.legacy,
      PhotoKind.dashboard,
      PhotoKind.receipt,
    ];
    final hasNoKey =
        _scanner == null &&
        !_session.entry.isEditing &&
        (widget.startWithPhotos || widget.onOpenSettings != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final minimum = 130 * MediaQuery.textScalerOf(context).scale(1);
            final cols =
                ((constraints.maxWidth + AppSpacing.xs) /
                        (minimum + AppSpacing.xs))
                    .floor()
                    .clamp(1, kinds.length);
            final width =
                (constraints.maxWidth - AppSpacing.xs * (cols - 1)) / cols;
            return Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final kind in kinds)
                  SizedBox(
                    width: width,
                    child: _PhotoSlot(
                      kind: kind,
                      photo: _session[kind],
                      onAdd: _busy ? null : () => _add(kind),
                      onOpen: () => showPhotoViewer(
                        context,
                        photos,
                        initialIndex: photos.indexOf(_session[kind]!),
                      ),
                      onRemove: _busy || _session.isStored(kind)
                          ? null
                          : () => _remove(_session[kind]!),
                      prominent: widget.startWithPhotos,
                    ),
                  ),
              ],
            );
          },
        ),
        if (_session.hasPending)
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              'Neue Fotos lokal behalten',
              style: theme.textTheme.titleSmall,
            ),
            subtitle: _session.keepPhotos
                ? null
                : const Text(
                    'Nur zur Ansicht. Neue Fotos werden nicht gespeichert.',
                  ),
            value: _session.keepPhotos,
            onChanged: (value) {
              setState(() => _session.keepPhotos = value);
              _notify();
            },
          ),
        if (_reading.isNotEmpty) ...[
          const LinearProgressIndicator(),
          Row(
            children: [
              Expanded(
                child: Text(
                  _reading.length == 1
                      ? '${_reading.single.kind.label} wird gelesen …'
                      : 'Beide Fotos werden gelesen …',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Flexible(
                child: TextButton(
                  onPressed: () {
                    // Ignore late replies. This does not undo a sent upload.
                    setState(_reading.clear);
                    _notify();
                  },
                  child: const Text('Selbst eintragen'),
                ),
              ),
            ],
          ),
        ],
        if (_notice case final notice?) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            notice,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.secondary),
          ),
        ],
        for (final failure in _failures.entries) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${failure.value} Du kannst die Werte von Hand eingeben.',
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.secondary),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _read(failure.key),
              icon: const Icon(Icons.refresh_rounded),
              label: Text('${failure.key.kind.label} erneut lesen'),
            ),
          ),
        ],
        if (hasNoKey && !_session.hasPending) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Fotos bleiben lokal. Mit einem OpenRouter-Key kannst du die Werte auslesen lassen.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (widget.onOpenSettings != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : _openSettings,
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('Einstellungen öffnen'),
              ),
            ),
        ],
      ],
    );
  }
}

class _PhotoSlot extends StatelessWidget {
  const _PhotoSlot({
    required this.kind,
    required this.photo,
    required this.prominent,
    required this.onAdd,
    required this.onOpen,
    required this.onRemove,
  });

  final PhotoKind kind;
  final ScanPhoto? photo;
  final bool prominent;
  final VoidCallback? onAdd;
  final VoidCallback onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = kind == PhotoKind.dashboard
        ? scheme.primary
        : scheme.secondary;
    final radius = BorderRadius.circular(AppRadii.medium);
    if (photo case final image?) {
      return Column(
        children: [
          SizedBox(
            height: 92,
            child: PhotoThumbnail(photo: image, onTap: onOpen),
          ),
          Row(
            children: [
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(kind.label, style: theme.textTheme.labelLarge),
              ),
              if (onRemove != null)
                IconButton(
                  onPressed: onRemove,
                  tooltip: '${kind.label} aus Entwurf entfernen',
                  icon: const Icon(Icons.close_rounded, size: 18),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(AppSpacing.xs),
                  child: Icon(Icons.lock_outline_rounded, size: 16),
                ),
            ],
          ),
        ],
      );
    }
    return Material(
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: accent.withValues(alpha: 0.32)),
      ),
      color: accent.withValues(alpha: 0.07),
      child: InkWell(
        borderRadius: radius,
        onTap: onAdd,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    kind == PhotoKind.dashboard
                        ? Icons.speed_rounded
                        : Icons.receipt_long_rounded,
                    size: prominent ? 29 : 21,
                    color: accent,
                  ),
                  const Spacer(),
                  Icon(Icons.add_a_photo_outlined, size: 20, color: accent),
                ],
              ),
              SizedBox(height: prominent ? AppSpacing.md : AppSpacing.xs),
              Text(kind.label, style: theme.textTheme.titleMedium),
              if (prominent)
                Text(
                  kind == PhotoKind.dashboard
                      ? 'km und Verbrauch'
                      : 'Liter und Betrag',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceSheet extends StatefulWidget {
  const _SourceSheet({
    required this.kind,
    required this.canRead,
    required this.autoRead,
  });
  final PhotoKind kind;
  final bool canRead;
  final bool autoRead;

  @override
  State<_SourceSheet> createState() => _SourceSheetState();
}

class _SourceSheetState extends State<_SourceSheet> {
  late bool _read = widget.canRead && widget.autoRead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.page,
        AppSpacing.xs,
        AppSpacing.page,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.kind.label} hinzufügen',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          if (widget.canRead)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Werte auslesen'),
              subtitle: Text(
                _read
                    ? 'Das Foto wird über OpenRouter an dein KI-Modell gesendet.'
                    : 'Das Foto bleibt auf diesem Gerät.',
              ),
              value: _read,
              onChanged: (value) => setState(() => _read = value),
            )
          else
            const Text('Das Foto bleibt auf diesem Gerät.'),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, (
              source: ImageSource.camera,
              read: _read,
            )),
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text('Kamera öffnen'),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(context, (
              source: ImageSource.gallery,
              read: _read,
            )),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Aus Galerie wählen'),
          ),
        ],
      ),
    );
  }
}
