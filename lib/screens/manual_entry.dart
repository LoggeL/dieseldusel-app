import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../models/fuel_entry.dart';
import '../models/fuel_log.dart';
import '../models/scan_session.dart';
import '../services/ai_scanner.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/entry_photos.dart';

class ManualEntryScreen extends StatefulWidget {
  const ManualEntryScreen({
    super.key,
    this.existingLog,
    this.startWithPhotos = false,
    this.picker,
    this.scanner,
    this.onOpenSettings,
    this.repository,
  });

  final FuelLog? existingLog;
  final bool startWithPhotos;
  final ImagePicker? picker;
  final AiScanner? scanner;
  final FutureOr<void> Function()? onOpenSettings;
  final FuelLogRepository? repository;

  @override
  State<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

class _ManualEntryScreenState extends State<ManualEntryScreen> {
  late final _repository = widget.repository ?? FuelLogRepository();
  late final _entry = FuelEntry(widget.existingLog);
  late final _controllers = {
    for (final field in EntryField.values)
      field: TextEditingController(text: _entry.text(field)),
  };
  final _keys = {
    for (final field in EntryField.values)
      field: GlobalKey<FormFieldState<String>>(),
  };
  final _form = GlobalKey<FormState>();
  final _dateKey = GlobalKey();
  late final _photos = ScanSession(_entry);
  bool _saving = false;
  bool _processingPhoto = false;
  bool _submitted = false;

  bool get _hasChanges => _entry.hasChanges || _photos.hasPending;
  bool get _canSave =>
      !_processingPhoto &&
      !_saving &&
      (!_entry.isEditing || _entry.hasChanges || _photos.toSave.isNotEmpty);

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _edit(VoidCallback update) {
    setState(() {
      update();
      for (final field in EntryField.values) {
        final controller = _controllers[field]!;
        final value = _entry.text(field);
        if (controller.text != value) controller.text = value;
      }
    });
  }

  Future<void> _pickDate() async {
    final initial = _entry.date ?? DateTime.now();
    final first = DateTime(2000);
    final last = DateTime.now().add(const Duration(days: 1));
    final result = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: initial.isAfter(last) ? initial : last,
      helpText: 'Tankdatum auswählen',
      cancelText: 'Abbrechen',
      confirmText: 'Übernehmen',
    );
    if (result != null && mounted) {
      setState(() => _entry.pickDate(result));
    }
  }

  Future<void> _confirmDiscard() async {
    if (_saving || !_hasChanges) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Änderungen verwerfen?'),
        content: Text(
          _photos.hasPending
              ? 'Deine Eingaben und die neu ausgewählten Fotos sind noch nicht gespeichert.'
              : 'Deine Eingaben sind noch nicht gespeichert.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Weiter bearbeiten'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Verwerfen'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (!_canSave) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitted = true);
    if (!_form.currentState!.validate() || _entry.date == null) {
      final key = _entry.date == null
          ? _dateKey
          : _keys[EntryField.values.firstWhere(
              (f) => _entry.error(f) != null,
            )]!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (key.currentContext case final fieldContext?) {
          Scrollable.ensureVisible(
            fieldContext,
            alignment: 0.3,
            duration: const Duration(milliseconds: 220),
          );
        }
      });
      return;
    }

    setState(() => _saving = true);
    try {
      final log = _entry.toLog();
      if (_entry.isEditing) {
        final count = await _repository.updateWithPhotos(log, _photos.toSave);
        if (count != 1) throw StateError('Eintrag nicht mehr vorhanden.');
      } else {
        await _repository.insertWithPhotos(log, _photos.toSave);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError
                ? error.message
                : _photos.toSave.isNotEmpty
                ? 'Speichern fehlgeschlagen. Prüfe den freien Speicher oder wähle die Fotos erneut aus.'
                : 'Speichern fehlgeschlagen. Deine Eingaben bleiben im Formular.',
          ),
        ),
      );
      return;
    }

    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isEditing = _entry.isEditing;
    final photosFirst = widget.startWithPhotos || isEditing;
    final photos = EntryPhotos(
      session: _photos,
      storage: _repository.imageStorageService,
      picker: widget.picker,
      scanner: widget.scanner,
      startWithPhotos: widget.startWithPhotos,
      onOpenSettings: widget.onOpenSettings,
      onChanged: (busy) => _edit(() => _processingPhoto = busy),
    );
    final title = isEditing
        ? 'Eintrag bearbeiten'
        : widget.startWithPhotos
        ? 'Foto-Scan'
        : 'Tankstopp erfassen';
    return PopScope<bool>(
      canPop: !_saving && !_processingPhoto && !_hasChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: FittedBox(fit: BoxFit.scaleDown, child: Text(title)),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: AbsorbPointer(
            absorbing: _saving,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.xs,
                AppSpacing.page,
                AppSpacing.xxl,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Form(
                    key: _form,
                    autovalidateMode: _submitted
                        ? AutovalidateMode.always
                        : AutovalidateMode.disabled,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (photosFirst) ...[
                          photos,
                          const SizedBox(height: AppSpacing.md),
                        ],
                        _TripSummary(
                          key: _dateKey,
                          entry: _entry,
                          onPickDate: _pickDate,
                        ),
                        if (_entry.hasLegacyZeros) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            'Gespeicherte Nullwerte bleiben erhalten, bis du sie änderst.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.secondary,
                            ),
                          ),
                        ],
                        const _Section(
                          icon: Icons.route_outlined,
                          title: 'Fahrt',
                        ),
                        _Pair(
                          first: _field(EntryField.odometer),
                          second: _field(EntryField.trip),
                        ),
                        const _Section(
                          icon: Icons.local_gas_station_outlined,
                          title: 'Tanken',
                        ),
                        _Pair(
                          first: _field(EntryField.liters),
                          second: _field(EntryField.costs),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _Pair(
                          first: _field(EntryField.price),
                          second: _Calculation(
                            entry: _entry,
                            onCalculate: () => _edit(_entry.calculate),
                          ),
                        ),
                        const _Section(
                          icon: Icons.edit_note_rounded,
                          title: 'Optional',
                        ),
                        _field(EntryField.computer),
                        const SizedBox(height: AppSpacing.sm),
                        TextFormField(
                          initialValue: _entry.note,
                          minLines: 1,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.newline,
                          onChanged: (value) =>
                              setState(() => _entry.note = value),
                          decoration: const InputDecoration(
                            labelText: 'Notiz',
                            hintText: 'Tankstelle, Route oder Besonderheiten',
                            alignLabelWithHint: true,
                          ),
                        ),
                        if (!photosFirst) ...[
                          const _Section(
                            icon: Icons.photo_camera_outlined,
                            title: 'Fotos',
                          ),
                          photos,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: Material(
          color: scheme.surface,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.symmetric(
              horizontal: AppSpacing.page,
              vertical: AppSpacing.sm,
            ),
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _canSave ? _save : null,
                    icon: _saving
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded),
                    label: Text(
                      _saving
                          ? 'Wird gespeichert …'
                          : isEditing
                          ? 'Änderungen speichern'
                          : 'Tankstopp speichern',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(EntryField field) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return TextFormField(
      key: _keys[field],
      controller: _controllers[field],
      keyboardType: TextInputType.numberWithOptions(
        decimal: field != EntryField.odometer,
      ),
      textInputAction: TextInputAction.next,
      onChanged: (value) => _edit(() => _entry.change(field, value)),
      validator: (_) => _entry.error(field),
      style: theme.textTheme.titleLarge?.copyWith(
        color: _entry.calculated == field ? scheme.primary : scheme.onSurface,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      decoration: InputDecoration(
        labelText: field.label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        suffixText: field.unit,
        suffixStyle: theme.textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.md,
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: AppSpacing.xs),
          Flexible(child: Text(title, style: theme.textTheme.titleMedium)),
          const SizedBox(width: AppSpacing.sm),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }
}

class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second, this.minWidth = 306});
  final double minWidth;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            minWidth * MediaQuery.textScalerOf(context).scale(1)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              const SizedBox(height: AppSpacing.sm),
              second,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}

class _TripSummary extends StatelessWidget {
  const _TripSummary({
    super.key,
    required this.entry,
    required this.onPickDate,
  });
  final FuelEntry entry;
  final VoidCallback onPickDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final amount = entry.consumption?.toStringAsFixed(1).replaceAll('.', ',');
    final date = entry.date;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(AppRadii.medium),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: _Pair(
          minWidth: 268,
          first: InkWell(
            onTap: onPickDate,
            borderRadius: BorderRadius.circular(AppRadii.small),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.dateIsDefault ? 'Tankdatum · heute' : 'Tankdatum',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        date == null
                            ? 'Tag wählen'
                            : DateFormat('dd.MM.yyyy').format(date),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: date == null ? scheme.error : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Icon(
                      Icons.edit_calendar_outlined,
                      color: scheme.primary,
                      size: 18,
                    ),
                  ],
                ),
              ],
            ),
          ),
          second: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Verbrauch',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                amount == null ? 'Noch offen' : '$amount L/100 km',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.secondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Calculation extends StatelessWidget {
  const _Calculation({required this.entry, required this.onCalculate});
  final FuelEntry entry;
  final VoidCallback onCalculate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (entry.canCalculate case final target?) {
      return OutlinedButton(
        onPressed: onCalculate,
        child: Text('${target.label} berechnen', textAlign: TextAlign.center),
      );
    }
    final calculated = entry.calculated;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Text(
        calculated != null
            ? '${calculated.label} automatisch berechnet'
            : entry.isEditing
            ? 'Ändere nur die Werte, die du korrigieren möchtest.'
            : 'Zwei Angaben reichen. Die dritte wird berechnet.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: calculated != null ? scheme.primary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
