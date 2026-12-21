import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/fuel_entry.dart';
import '../models/fuel_log.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';

class ManualEntryScreen extends StatefulWidget {
  const ManualEntryScreen({
    super.key,
    this.existingLog,
    this.sourceImagePath,
    this.secondImagePath,
    this.repository,
  });

  final FuelLog? existingLog;
  final String? sourceImagePath;
  // The second scan is only a reference during review. Storage still uses the
  // original first image and the existing per-entry path.
  final String? secondImagePath;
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
  final _images = <File>[];
  bool _saving = false;
  bool _submitted = false;
  bool _datePicked = false;

  bool get _fromScan => !_entry.isEditing && widget.existingLog != null;

  @override
  void initState() {
    super.initState();
    for (final path in [widget.sourceImagePath, widget.secondImagePath]) {
      if (path != null) _images.add(File(path));
    }
    if (_entry.isEditing && _images.isEmpty) _loadSavedImage();
  }

  Future<void> _loadSavedImage() async {
    try {
      final image = await _repository.imageStorageService.getImage(
        widget.existingLog!.id!,
      );
      if (image != null && mounted) setState(() => _images.add(image));
    } on Exception {
      // The row is still editable when the optional photo is unavailable.
    }
  }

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
      setState(() {
        _entry.date = result;
        _datePicked = true;
      });
    }
  }

  Future<void> _confirmDiscard() async {
    if (_saving || !_entry.hasChanges) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Änderungen verwerfen?'),
        content: const Text('Deine Eingaben sind noch nicht gespeichert.'),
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
    if (_saving) return;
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
        final count = await _repository.updateLog(log);
        if (count != 1) throw StateError('Eintrag nicht mehr vorhanden.');
      } else {
        String? imageToKeep;
        if (widget.sourceImagePath case final source?) {
          final prefs = await SharedPreferences.getInstance();
          if (prefs.getBool('save_scan_images') == true) imageToKeep = source;
        }
        await _repository.insertLog(log, sourceImagePath: imageToKeep);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError
                ? error.message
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
    final title = isEditing
        ? 'Eintrag bearbeiten'
        : _fromScan
        ? 'Scan prüfen'
        : 'Tankstopp erfassen';
    return PopScope<bool>(
      canPop: !_saving && !_entry.hasChanges,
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
                AppSpacing.md,
                AppSpacing.xs,
                AppSpacing.md,
                AppSpacing.xxl,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Form(
                    key: _form,
                    autovalidateMode: _submitted
                        ? AutovalidateMode.always
                        : AutovalidateMode.disabled,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_images.isNotEmpty) ...[
                          Row(
                            children: [
                              for (final (index, image) in _images.indexed) ...[
                                if (index > 0)
                                  const SizedBox(width: AppSpacing.sm),
                                Expanded(child: _Photo(image: image)),
                              ],
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                        if (_fromScan) ...[
                          Text(
                            'Vergleiche die Werte mit dem Foto und ergänze leere Felder.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                        if (_entry.hasLegacyZeros) ...[
                          const _Hint(
                            text:
                                'Dieser Eintrag enthält Nullwerte. Du kannst sie bei Bedarf ergänzen oder unverändert lassen.',
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                        _Group(
                          icon: Icons.route_rounded,
                          title: 'Fahrt',
                          children: [
                            _DateField(
                              key: _dateKey,
                              date: _entry.date,
                              showDefault:
                                  _fromScan &&
                                  widget.existingLog!.date.isEmpty &&
                                  !_datePicked,
                              onTap: _pickDate,
                            ),
                            _Pair(
                              first: _field(EntryField.odometer),
                              second: _field(EntryField.trip),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _Group(
                          title: 'Tankvorgang',
                          icon: Icons.local_gas_station_rounded,
                          children: [
                            if (!isEditing && _entry.calculated == null)
                              Text(
                                'Zwei Angaben reichen. Wir berechnen die dritte.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            _Pair(
                              first: _field(EntryField.liters),
                              second: _field(EntryField.costs),
                            ),
                            _Pair(
                              first: _field(EntryField.price),
                              second: _Consumption(value: _entry.consumption),
                            ),
                            if (_entry.calculated case final field?)
                              Text(
                                '${field.label} automatisch berechnet',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.primary,
                                ),
                              )
                            else if (_entry.canCalculate case final field?)
                              OutlinedButton.icon(
                                onPressed: () => _edit(_entry.calculate),
                                icon: const Icon(Icons.calculate_outlined),
                                label: Text('${field.label} berechnen'),
                              ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _Group(
                          icon: Icons.notes_rounded,
                          title: 'Optional',
                          children: [
                            _field(EntryField.computer),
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
                                hintText:
                                    'Tankstelle, Route oder Besonderheiten',
                                alignLabelWithHint: true,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: Material(
          color: scheme.surfaceContainerLow,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _saving || (isEditing && !_entry.hasChanges)
                        ? null
                        : _save,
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
    final scheme = Theme.of(context).colorScheme;
    return TextFormField(
      key: _keys[field],
      controller: _controllers[field],
      keyboardType: TextInputType.numberWithOptions(
        decimal: field != EntryField.odometer,
      ),
      textInputAction: TextInputAction.next,
      onChanged: (value) => _edit(() => _entry.change(field, value)),
      validator: (_) => _entry.error(field),
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: _entry.calculated == field ? scheme.primary : scheme.onSurface,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      decoration: InputDecoration(
        labelText: field.label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        suffixText: field.unit,
        fillColor: scheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.md,
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({
    required this.icon,
    required this.title,
    required this.children,
  });
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSurfaceCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 21, color: theme.colorScheme.primary),
              const SizedBox(width: AppSpacing.xs),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          for (final child in children) ...[
            const SizedBox(height: AppSpacing.md),
            child,
          ],
        ],
      ),
    );
  }
}

class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second});
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            282 * MediaQuery.textScalerOf(context).scale(1)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              const SizedBox(height: AppSpacing.md),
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

class _DateField extends StatelessWidget {
  const _DateField({
    super.key,
    required this.date,
    required this.onTap,
    required this.showDefault,
  });
  final DateTime? date;
  final VoidCallback onTap;
  final bool showDefault;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(AppRadii.medium),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.medium),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.calendar_today_outlined,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  date == null
                      ? 'Bitte Tankdatum wählen'
                      : '${DateFormat('dd.MM.yyyy').format(date!)}${showDefault ? ' (heute voreingestellt)' : ''}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: date == null ? theme.colorScheme.error : null,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.edit_outlined,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline_rounded,
          color: theme.colorScheme.secondary,
          size: 19,
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
      ],
    );
  }
}

class _Consumption extends StatelessWidget {
  const _Consumption({required this.value});
  final double? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = value?.toStringAsFixed(1).replaceAll('.', ',');
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondary.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppRadii.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Verbrauch',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            amount == null ? 'Noch offen' : '$amount L/100 km',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.secondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.image});
  final File image;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      semanticLabel: 'Scan-Foto vergrößern',
      padding: EdgeInsets.zero,
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => Dialog.fullscreen(
          child: Scaffold(
            appBar: AppBar(title: const Text('Scan-Foto')),
            body: InteractiveViewer(
              minScale: 0.8,
              maxScale: 5,
              child: Center(child: _image(fullSize: true)),
            ),
          ),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.medium),
        child: SizedBox(
          height: 112,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _image(fullSize: false),
              const Positioned(
                bottom: AppSpacing.xs,
                right: AppSpacing.xs,
                child: CircleAvatar(
                  backgroundColor: Colors.black54,
                  radius: 16,
                  child: Icon(Icons.zoom_in, size: 20, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _image({required bool fullSize}) => Image.file(
    image,
    cacheWidth: fullSize ? null : 480,
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) =>
        const Center(child: Text('Foto nicht verfügbar')),
  );
}
