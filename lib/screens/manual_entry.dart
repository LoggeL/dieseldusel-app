import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/fuel_log.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../utils/app_number.dart';
import '../widgets/app_ui.dart';

class ManualEntryScreen extends StatefulWidget {
  final FuelLog? existingLog;
  final String? sourceImagePath;

  const ManualEntryScreen({super.key, this.existingLog, this.sourceImagePath});

  @override
  State<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

enum _FuelValue { liters, costs, price }

class _ManualEntryScreenState extends State<ManualEntryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _repository = FuelLogRepository();

  final _totalKmCtrl = TextEditingController();
  final _tripKmCtrl = TextEditingController();
  final _litersCtrl = TextEditingController();
  final _costsCtrl = TextEditingController();
  final _eurPerLiterCtrl = TextEditingController();
  final _consumptionBcCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  late DateTime _date;
  late String _initialSnapshot;
  File? _previewImage;
  _FuelValue? _autoCalculatedField;
  bool _saving = false;
  bool _allowPop = false;

  bool get _isEditingPersistedLog => widget.existingLog?.id != null;

  bool get _hasUnsavedChanges => _snapshot() != _initialSnapshot;

  double? get _calculatedConsumption {
    final liters = tryParseAppDouble(_litersCtrl.text);
    final tripKm = tryParseAppDouble(_tripKmCtrl.text);
    if (liters == null || tripKm == null || liters <= 0 || tripKm <= 0) {
      return null;
    }
    return liters / tripKm * 100;
  }

  @override
  void initState() {
    super.initState();
    final log = widget.existingLog;
    _date = log == null
        ? DateTime.now()
        : tryParseAppDate(log.date) ?? DateTime.now();

    if (log != null) {
      _totalKmCtrl.text = log.totalKm.toString();
      _tripKmCtrl.text = _formatInput(log.tripKm, 1);
      _litersCtrl.text = _formatInput(log.liters, 2);
      _costsCtrl.text = _formatInput(log.costs, 2);
      _eurPerLiterCtrl.text = _formatInput(log.euroPerLiter, 3);
      _consumptionBcCtrl.text = log.consumptionBordcomputer == null
          ? ''
          : _formatInput(log.consumptionBordcomputer!, 1);
      _noteCtrl.text = log.note;
    }

    final sourcePath = widget.sourceImagePath;
    if (sourcePath != null) {
      final sourceFile = File(sourcePath);
      if (sourceFile.existsSync()) _previewImage = sourceFile;
    }

    if (log?.id != null && _previewImage == null) {
      _repository.imageStorageService.getImage(log!.id!).then((file) {
        if (file != null && mounted) setState(() => _previewImage = file);
      });
    }

    _initialSnapshot = _snapshot();
  }

  @override
  void dispose() {
    _totalKmCtrl.dispose();
    _tripKmCtrl.dispose();
    _litersCtrl.dispose();
    _costsCtrl.dispose();
    _eurPerLiterCtrl.dispose();
    _consumptionBcCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String _snapshot() {
    return <String>[
      DateFormat('yyyy-MM-dd').format(_date),
      _totalKmCtrl.text,
      _tripKmCtrl.text,
      _litersCtrl.text,
      _costsCtrl.text,
      _eurPerLiterCtrl.text,
      _consumptionBcCtrl.text,
      _noteCtrl.text,
    ].join('\u241f');
  }

  String _formatInput(double value, int decimals) {
    var formatted = value.toStringAsFixed(decimals);
    formatted = formatted.replaceFirst(RegExp(r'\.?0+$'), '');
    return formatted.replaceAll('.', ',');
  }

  void _notifyChanged([String? _]) {
    if (mounted) setState(() {});
  }

  void _onFuelValueChanged(_FuelValue changed, String value) {
    if (_autoCalculatedField == changed) _autoCalculatedField = null;
    if (value.trim().isNotEmpty) _applyAutoCalculation();
    _notifyChanged();
  }

  void _applyAutoCalculation() {
    final costs = tryParseAppDouble(_costsCtrl.text);
    final price = tryParseAppDouble(_eurPerLiterCtrl.text);
    final liters = tryParseAppDouble(_litersCtrl.text);

    if (costs != null &&
        costs > 0 &&
        price != null &&
        price > 0 &&
        (_litersCtrl.text.trim().isEmpty ||
            _autoCalculatedField == _FuelValue.liters)) {
      _litersCtrl.text = _formatInput(costs / price, 2);
      _autoCalculatedField = _FuelValue.liters;
      return;
    }

    if (costs != null &&
        costs > 0 &&
        liters != null &&
        liters > 0 &&
        (_eurPerLiterCtrl.text.trim().isEmpty ||
            _autoCalculatedField == _FuelValue.price)) {
      _eurPerLiterCtrl.text = _formatInput(costs / liters, 3);
      _autoCalculatedField = _FuelValue.price;
      return;
    }

    if (liters != null &&
        liters > 0 &&
        price != null &&
        price > 0 &&
        (_costsCtrl.text.trim().isEmpty ||
            _autoCalculatedField == _FuelValue.costs)) {
      _costsCtrl.text = _formatInput(liters * price, 2);
      _autoCalculatedField = _FuelValue.costs;
    }
  }

  String? get _autoCalculationMessage {
    return switch (_autoCalculatedField) {
      _FuelValue.liters => 'Getankte Menge automatisch berechnet',
      _FuelValue.costs => 'Gesamtkosten automatisch berechnet',
      _FuelValue.price => 'Preis pro Liter automatisch berechnet',
      null => null,
    };
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      helpText: 'Tankdatum auswählen',
      cancelText: 'Abbrechen',
      confirmText: 'Übernehmen',
    );
    if (picked != null && picked != _date && mounted) {
      setState(() => _date = picked);
    }
  }

  Future<bool> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.edit_note_rounded),
        title: const Text('Änderungen verwerfen?'),
        content: const Text('Deine Eingaben wurden noch nicht gespeichert.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Weiter bearbeiten'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Verwerfen'),
          ),
        ],
      ),
    );
    return discard ?? false;
  }

  Future<void> _handleBlockedPop() async {
    if (!_hasUnsavedChanges || _saving) return;
    if (!await _confirmDiscard() || !mounted) return;
    setState(() => _allowPop = true);
    await Future<void>.delayed(Duration.zero);
    if (mounted) Navigator.pop(context);
  }

  String? _requiredIntegerValidator(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'Kilometerstand fehlt.';
    final value = tryParseAppInt(raw);
    if (value == null) return 'Bitte eine ganze Zahl eingeben.';
    if (value <= 0) return 'Der Kilometerstand muss größer als 0 sein.';
    if (value > 9999999) return 'Bitte den Kilometerstand prüfen.';
    return null;
  }

  String? Function(String?) _numberValidator({
    required String label,
    required double maximum,
    bool required = true,
  }) {
    return (raw) {
      final text = raw?.trim() ?? '';
      if (text.isEmpty) return required ? '$label fehlt.' : null;
      final value = tryParseAppDouble(text);
      if (value == null) return 'Bitte eine gültige Zahl eingeben.';
      if (value <= 0) return '$label muss größer als 0 sein.';
      if (value > maximum) return 'Bitte $label prüfen.';
      return null;
    };
  }

  Future<void> _save() async {
    if (_saving) return;
    _applyAutoCalculation();
    setState(() {});
    if (!_formKey.currentState!.validate()) return;

    final log = FuelLog(
      id: _isEditingPersistedLog ? widget.existingLog?.id : null,
      date: DateFormat('yyyy-MM-dd').format(_date),
      totalKm: tryParseAppInt(_totalKmCtrl.text)!,
      tripKm: tryParseAppDouble(_tripKmCtrl.text)!,
      liters: tryParseAppDouble(_litersCtrl.text)!,
      costs: tryParseAppDouble(_costsCtrl.text)!,
      euroPerLiter: tryParseAppDouble(_eurPerLiterCtrl.text)!,
      consumptionBordcomputer: _consumptionBcCtrl.text.trim().isEmpty
          ? null
          : tryParseAppDouble(_consumptionBcCtrl.text),
      note: _noteCtrl.text.trim(),
    );

    setState(() => _saving = true);
    try {
      if (_isEditingPersistedLog) {
        await _repository.updateLog(log);
      } else {
        String? imageToKeep;
        if (widget.sourceImagePath case final sourceImagePath?) {
          final prefs = await SharedPreferences.getInstance();
          final saveImages = prefs.getBool('save_scan_images') ?? false;
          if (saveImages) imageToKeep = sourceImagePath;
        }
        await _repository.insertLog(log, sourceImagePath: imageToKeep);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Speichern fehlgeschlagen: $error')),
        );
      }
      return;
    }

    if (!mounted) return;
    _initialSnapshot = _snapshot();
    _allowPop = true;
    Navigator.pop(context, true);
  }

  Future<void> _showImage() async {
    final file = _previewImage;
    if (file == null) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Scan-Foto'),
            leading: IconButton(
              onPressed: () => Navigator.pop(dialogContext),
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Schließen',
            ),
          ),
          body: InteractiveViewer(
            minScale: 0.8,
            maxScale: 5,
            child: Center(
              child: Image.file(
                file,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const AppEmptyState(
                  icon: Icons.broken_image_outlined,
                  title: 'Foto nicht verfügbar',
                  message: 'Die Bilddatei konnte nicht geöffnet werden.',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = _isEditingPersistedLog;
    return PopScope<Object?>(
      canPop: _allowPop || !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBlockedPop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(isEditing ? 'Eintrag bearbeiten' : 'Tankstopp'),
        ),
        body: Form(
          key: _formKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.page,
                  AppSpacing.sm,
                  AppSpacing.page,
                  AppSpacing.xxl,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 780),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PageIntro(
                          eyebrow: isEditing ? 'Fahrtenbuch' : 'Neuer Eintrag',
                          title: isEditing
                              ? 'Tankstopp aktualisieren'
                              : widget.existingLog == null
                              ? 'Tankstopp erfassen'
                              : 'Scan prüfen',
                          subtitle: widget.existingLog != null && !isEditing
                              ? 'Kontrolliere die erkannten Werte und ergänze fehlende Angaben.'
                              : 'Ein klarer Datensatz macht Verbrauch und Kosten vergleichbar.',
                        ),
                        if (_previewImage != null) ...[
                          const SizedBox(height: AppSpacing.xl),
                          _ImagePreview(
                            file: _previewImage!,
                            onTap: _showImage,
                          ),
                        ],
                        const SizedBox(height: AppSpacing.xl),
                        _EntrySection(
                          icon: Icons.route_rounded,
                          title: 'Fahrt',
                          subtitle: 'Wann und wie weit bist du gefahren?',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _DateField(date: _date, onTap: _pickDate),
                              const SizedBox(height: AppSpacing.sm),
                              _FieldGrid(
                                children: [
                                  _buildNumberField(
                                    controller: _totalKmCtrl,
                                    label: 'Kilometerstand',
                                    suffix: 'km',
                                    icon: Icons.speed_rounded,
                                    validator: _requiredIntegerValidator,
                                    decimal: false,
                                  ),
                                  _buildNumberField(
                                    controller: _tripKmCtrl,
                                    label: 'Strecke seit letztem Tanken',
                                    suffix: 'km',
                                    icon: Icons.alt_route_rounded,
                                    validator: _numberValidator(
                                      label: 'Strecke',
                                      maximum: 10000,
                                    ),
                                    onChanged: _notifyChanged,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _EntrySection(
                          icon: Icons.local_gas_station_rounded,
                          title: 'Tankvorgang',
                          subtitle:
                              'Zwei Werte genügen – der fehlende dritte wird berechnet.',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _FieldGrid(
                                children: [
                                  _buildNumberField(
                                    controller: _litersCtrl,
                                    label: 'Getankte Menge',
                                    suffix: 'L',
                                    icon: Icons.water_drop_outlined,
                                    validator: _numberValidator(
                                      label: 'Getankte Menge',
                                      maximum: 500,
                                    ),
                                    onChanged: (value) => _onFuelValueChanged(
                                      _FuelValue.liters,
                                      value,
                                    ),
                                  ),
                                  _buildNumberField(
                                    controller: _costsCtrl,
                                    label: 'Gesamtkosten',
                                    suffix: '€',
                                    icon: Icons.payments_outlined,
                                    validator: _numberValidator(
                                      label: 'Gesamtkosten',
                                      maximum: 10000,
                                    ),
                                    onChanged: (value) => _onFuelValueChanged(
                                      _FuelValue.costs,
                                      value,
                                    ),
                                  ),
                                  _buildNumberField(
                                    controller: _eurPerLiterCtrl,
                                    label: 'Preis pro Liter',
                                    suffix: '€/L',
                                    icon: Icons.sell_outlined,
                                    validator: _numberValidator(
                                      label: 'Preis pro Liter',
                                      maximum: 10,
                                    ),
                                    onChanged: (value) => _onFuelValueChanged(
                                      _FuelValue.price,
                                      value,
                                    ),
                                  ),
                                ],
                              ),
                              if (_autoCalculationMessage != null) ...[
                                const SizedBox(height: AppSpacing.sm),
                                Text(
                                  _autoCalculationMessage!,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ],
                              const SizedBox(height: AppSpacing.md),
                              _ConsumptionPreview(
                                consumption: _calculatedConsumption,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _EntrySection(
                          icon: Icons.tune_rounded,
                          title: 'Optional',
                          subtitle: 'Zusätzliche Werte für spätere Vergleiche.',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _FieldGrid(
                                children: [
                                  _buildNumberField(
                                    controller: _consumptionBcCtrl,
                                    label: 'Bordcomputer-Verbrauch',
                                    suffix: 'l/100 km',
                                    icon: Icons.monitor_heart_outlined,
                                    validator: _numberValidator(
                                      label: 'Bordcomputer-Verbrauch',
                                      maximum: 100,
                                      required: false,
                                    ),
                                    onChanged: _notifyChanged,
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              TextFormField(
                                controller: _noteCtrl,
                                minLines: 3,
                                maxLines: 6,
                                maxLength: 500,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                textInputAction: TextInputAction.newline,
                                onChanged: _notifyChanged,
                                decoration: const InputDecoration(
                                  labelText: 'Notiz',
                                  hintText:
                                      'Tankstelle, Route oder Besonderheiten',
                                  alignLabelWithHint: true,
                                  prefixIcon: Icon(Icons.notes_rounded),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        bottomNavigationBar: _SaveBar(
          isSaving: _saving,
          isEditing: isEditing,
          onSave: _save,
        ),
      ),
    );
  }

  Widget _buildNumberField({
    required TextEditingController controller,
    required String label,
    required String suffix,
    required IconData icon,
    required FormFieldValidator<String> validator,
    bool decimal = true,
    ValueChanged<String>? onChanged,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      textInputAction: TextInputAction.next,
      onChanged: onChanged ?? _notifyChanged,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        suffixText: suffix,
        prefixIcon: Icon(icon),
      ),
    );
  }
}

class _EntrySection extends StatelessWidget {
  const _EntrySection({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadii.small),
                ),
                child: Icon(icon, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          child,
        ],
      ),
    );
  }
}

class _FieldGrid extends StatelessWidget {
  const _FieldGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final useColumns = constraints.maxWidth >= 560 && textScale <= 1.35;
        final width = useColumns
            ? (constraints.maxWidth - AppSpacing.sm) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.date, required this.onTap});

  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = DateFormat('dd.MM.yyyy').format(date);
    return Semantics(
      button: true,
      label: 'Tankdatum $label ändern',
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadii.medium),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.medium),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.calendar_month_rounded,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tankdatum',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(label, style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Icon(
                  Icons.edit_calendar_rounded,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConsumptionPreview extends StatelessWidget {
  const _ConsumptionPreview({required this.consumption});

  final double? consumption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = consumption == null
        ? 'Wird aus Litern und Strecke berechnet'
        : '${consumption!.toStringAsFixed(1).replaceAll('.', ',')} l/100 km';
    return Semantics(
      label: consumption == null
          ? 'Berechneter Verbrauch noch nicht verfügbar'
          : 'Berechneter Verbrauch $value',
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondary.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(AppRadii.medium),
          border: Border.all(
            color: theme.colorScheme.secondary.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.insights_rounded, color: theme.colorScheme.secondary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Berechneter Verbrauch',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    value,
                    style: consumption == null
                        ? theme.textTheme.bodyMedium
                        : theme.textTheme.titleLarge?.copyWith(
                            color: theme.colorScheme.secondary,
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImagePreview extends StatelessWidget {
  const _ImagePreview({required this.file, required this.onTap});

  final File file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSurfaceCard(
      onTap: onTap,
      semanticLabel: 'Scan-Foto öffnen und vergrößern',
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.large - 1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 7,
              child: ColoredBox(
                color: theme.colorScheme.surfaceContainerLowest,
                child: Image.file(
                  file,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.broken_image_outlined,
                    color: theme.colorScheme.onSurfaceVariant,
                    size: 40,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.image_outlined,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  const Expanded(child: Text('Scan-Foto zur Kontrolle')),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    'Vergrößern',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.isSaving,
    required this.isEditing,
    required this.onSave,
  });

  final bool isSaving;
  final bool isEditing;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(
          AppSpacing.page,
          AppSpacing.sm,
          AppSpacing.page,
          AppSpacing.sm,
        ),
        child: Align(
          alignment: Alignment.center,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: isSaving ? null : onSave,
                icon: isSaving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(
                  isSaving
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
    );
  }
}
