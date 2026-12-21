import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/scan_photo.dart';
import '../models/scan_session.dart';
import '../platform/platform.dart';
import '../services/ai_scanner.dart';
import '../services/image_storage_service.dart';
import '../services/photo_optimizer.dart';
import '../theme/app_theme.dart';
import '../services/scan_preferences.dart';
import 'motion.dart';
import 'photo_viewer.dart';

/// A warm tone for hints that ask for a second look, in both themes.
Color cautionColor(ColorScheme scheme) =>
    scheme.brightness == Brightness.dark ? scheme.primary : scheme.secondary;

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
      final photo = ScanPhoto(
        kind,
        await optimizePhoto(await pickedPath(image)),
      );
      if (!mounted) return;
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
    if (_storageUnavailable) {
      return Text(
        'Fotos können gerade nicht geladen werden. Die gespeicherten Bilder bleiben erhalten.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: cautionColor(scheme),
        ),
      );
    }
    final photos = _session.photos;
    final kinds = [
      if (_session.isStored(PhotoKind.legacy)) PhotoKind.legacy,
      PhotoKind.dashboard,
      PhotoKind.receipt,
    ];
    final canRead = _scanner != null && !_session.entry.isEditing;
    final offersSetup =
        !_loading &&
        _scanner == null &&
        !_session.entry.isEditing &&
        !_session.hasPending &&
        widget.onOpenSettings != null;
    final note = theme.textTheme.bodyMedium?.copyWith(
      color: cautionColor(scheme),
    );
    return SmoothHeight(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final minimum = 136 * MediaQuery.textScalerOf(context).scale(1);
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
                        reading: _reading.contains(_session[kind]),
                        prominent: canRead && widget.startWithPhotos,
                        onAdd: _busy || _loading ? null : () => _add(kind),
                        onOpen: () => showPhotoViewer(
                          context,
                          photos,
                          initialIndex: photos.indexOf(_session[kind]!),
                        ),
                        onRemove: _busy || _session.isStored(kind)
                            ? null
                            : () => _remove(_session[kind]!),
                        isStored: _session.isStored(kind),
                      ),
                    ),
                ],
              );
            },
          ),
          if (_reading.isNotEmpty)
            Row(
              children: [
                const SizedBox(width: AppSpacing.xxs),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _reading.length == 1
                          ? '${_reading.single.kind.label} wird gelesen …'
                          : 'Beide Fotos werden gelesen …',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    heightFactor: 1,
                    child: TextButton(
                      onPressed: () {
                        // Ignore late replies. This does not undo a sent upload.
                        setState(_reading.clear);
                        _notify();
                      },
                      child: const Text('Selbst eintragen'),
                    ),
                  ),
                ),
              ],
            ),
          // One row for either state, so the fields move at most once.
          if (_session.hasPending && _reading.isEmpty)
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                contentPadding: const EdgeInsets.only(left: AppSpacing.xxs),
                dense: true,
                title: Text(
                  'Neue Fotos lokal behalten',
                  style: theme.textTheme.bodyMedium,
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
            ),
          if (_notice case final notice?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(notice, style: note),
          ],
          for (final failure in _failures.entries) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${failure.value} Du kannst die Werte von Hand eingeben.',
              style: note,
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
          if (offersSetup)
            // Stays one quiet line where it fits and wraps where it does not.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.xxs),
                  child: Text(
                    'Fotos automatisch auslesen?',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : _openSettings,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxs,
                    ),
                  ),
                  child: const Text('Einstellungen öffnen'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// One height for every state, so taking a photo never moves the fields.
class _PhotoSlot extends StatelessWidget {
  const _PhotoSlot({
    required this.kind,
    required this.photo,
    required this.reading,
    required this.prominent,
    required this.isStored,
    required this.onAdd,
    required this.onOpen,
    required this.onRemove,
  });

  final PhotoKind kind;
  final ScanPhoto? photo;
  final bool reading;
  final bool prominent;
  final bool isStored;
  final VoidCallback? onAdd;
  final VoidCallback onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final photo = this.photo;
    final loud = prominent && photo == null;
    final ink = loud ? scheme.onPrimaryContainer : scheme.onSurface;
    return PressScale(
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.base),
        curve: AppMotion.move,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: loud ? scheme.primaryContainer : scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(AppRadii.medium),
        ),
        constraints: const BoxConstraints(minHeight: 60),
        child: Material(
          type: MaterialType.transparency,
          child: photo == null
              ? InkWell(
                  onTap: onAdd,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          kind == PhotoKind.dashboard
                              ? Icons.speed_rounded
                              : Icons.receipt_long_rounded,
                          size: 24,
                          color: loud
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                kind.label,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: ink,
                                ),
                              ),
                              Text(
                                loud ? 'auslesen' : 'Foto anhängen',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: loud ? ink : scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        button: true,
                        label: '${kind.label} vergrößern',
                        excludeSemantics: true,
                        onTap: onOpen,
                        child: InkWell(
                          onTap: onOpen,
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.xs - 2),
                            child: Row(
                              children: [
                                SizedBox.square(
                                  dimension: 48,
                                  child: _Scanning(
                                    active: reading,
                                    child: PhotoThumbnail(
                                      photo: photo,
                                      cacheWidth: 192,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Expanded(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      kind.label,
                                      style: theme.textTheme.labelLarge,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (!isStored)
                      IconButton(
                        onPressed: onRemove,
                        tooltip: '${kind.label} aus Entwurf entfernen',
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A light that passes over the photo while its values are being read.
class _Scanning extends StatefulWidget {
  const _Scanning({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_Scanning> createState() => _ScanningState();
}

class _ScanningState extends State<_Scanning>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Scanning oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _sync();
  }

  void _sync() {
    if (widget.active && !AppMotion.reduced(context)) {
      _controller.repeat(reverse: true);
    } else {
      _controller
        ..stop()
        ..value = 0.5;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (widget.active)
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.small),
            child: ColoredBox(
              color: Colors.black26,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) => Align(
                  alignment: Alignment(
                    0,
                    Curves.easeInOut.transform(_controller.value) * 2 - 1,
                  ),
                  child: child,
                ),
                child: const SizedBox(
                  height: 3,
                  width: double.infinity,
                  child: ColoredBox(color: AppColors.diesel),
                ),
              ),
            ),
          ),
      ],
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
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          if (widget.canRead)
            SwitchListTile(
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
