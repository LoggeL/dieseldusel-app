import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/fuel_log.dart';
import '../services/ai_scanner.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import 'manual_entry.dart';

enum ScanStep {
  chooseFirst,
  scanningFirst,
  chooseSecond,
  scanningSecond,
  review,
}

enum ScanKind { dashboard, receipt }

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _picker = ImagePicker();

  ScanStep _step = ScanStep.chooseFirst;
  ScanKind? _firstType;
  ScanKind? _scanningKind;
  String? _error;
  String? _activeImagePath;
  String? _firstImagePath;
  String? _secondImagePath;

  double? _consumption;
  double? _tripKm;
  double? _pricePerLiter;
  double? _totalCost;
  double? _liters;
  int? _totalKm;
  String? _scanDate;

  bool get _isScanning =>
      _step == ScanStep.scanningFirst || _step == ScanStep.scanningSecond;

  int get _currentStepIndex {
    return switch (_step) {
      ScanStep.chooseFirst || ScanStep.scanningFirst => 0,
      ScanStep.chooseSecond || ScanStep.scanningSecond => 1,
      ScanStep.review => 2,
    };
  }

  double? get _effectiveLiters {
    if (_liters != null && _liters! > 0) return _liters;
    if (_totalCost != null &&
        _totalCost! > 0 &&
        _pricePerLiter != null &&
        _pricePerLiter! > 0) {
      return _totalCost! / _pricePerLiter!;
    }
    return null;
  }

  List<String> get _missingFields {
    final missing = <String>[];
    if (_totalKm == null || _totalKm! <= 0) missing.add('Kilometerstand');
    if (_tripKm == null || _tripKm! <= 0) missing.add('Fahrstrecke');
    if (_effectiveLiters == null || _effectiveLiters! <= 0) {
      missing.add('getankte Menge');
    }
    if (_totalCost == null || _totalCost! <= 0) {
      missing.add('Gesamtkosten');
    }
    if (_pricePerLiter == null || _pricePerLiter! <= 0) {
      missing.add('Preis pro Liter');
    }
    return missing;
  }

  double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim().replaceAll(',', '.'));
  }

  int? _toInt(dynamic value) {
    final parsed = _toDouble(value);
    return parsed?.round();
  }

  bool _hasDashboardData({double? consumption, int? totalKm, double? tripKm}) {
    return (consumption != null && consumption > 0) ||
        (totalKm != null && totalKm > 0) ||
        (tripKm != null && tripKm > 0);
  }

  bool _hasReceiptData({
    double? pricePerLiter,
    double? totalCost,
    double? liters,
    String? scanDate,
  }) {
    return (pricePerLiter != null && pricePerLiter > 0) ||
        (totalCost != null && totalCost > 0) ||
        (liters != null && liters > 0) ||
        scanDate != null;
  }

  String _kindLabel(ScanKind kind) {
    return kind == ScanKind.dashboard ? 'Armaturenbrett' : 'Kassenzettel';
  }

  String _friendlyError(Object error) {
    return error.toString().replaceFirst('Exception: ', '').trim();
  }

  String _formatNumber(double value, int decimals) {
    return value.toStringAsFixed(decimals).replaceAll('.', ',');
  }

  Future<XFile?> _pickImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => Padding(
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
            const SectionHeader(
              title: 'Foto auswählen',
              subtitle:
                  'Nimm ein neues Foto auf oder verwende ein vorhandenes.',
            ),
            const SizedBox(height: AppSpacing.md),
            AppSurfaceCard(
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
              semanticLabel: 'Kamera öffnen',
              child: const _SourceRow(
                icon: Icons.photo_camera_rounded,
                title: 'Kamera',
                subtitle: 'Direkt ein gut ausgeleuchtetes Foto aufnehmen',
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppSurfaceCard(
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
              semanticLabel: 'Foto aus Galerie auswählen',
              child: const _SourceRow(
                icon: Icons.photo_library_rounded,
                title: 'Galerie',
                subtitle: 'Ein bereits aufgenommenes Bild verwenden',
              ),
            ),
          ],
        ),
      ),
    );
    if (source == null) return null;
    try {
      return await _picker.pickImage(source: source);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = source == ImageSource.camera
              ? 'Die Kamera konnte nicht geöffnet werden. Prüfe die Kameraberechtigung in den Android-Einstellungen.'
              : 'Das Foto konnte nicht geöffnet werden. Prüfe den Zugriff auf deine Galerie.';
        });
      }
      return null;
    }
  }

  Future<String?> _getApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('openrouter_api_key');
  }

  Future<String> _getModel() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('openrouter_model') ??
        'google/gemini-3-flash-preview';
  }

  Future<void> _scanDashboard() async {
    final apiKey = await _getApiKey();
    if (!mounted) return;
    if (apiKey == null || apiKey.isEmpty) {
      setState(() {
        _error =
            'Hinterlege zuerst deinen OpenRouter API-Key in den Einstellungen.';
      });
      return;
    }

    final image = await _pickImage();
    if (image == null || !mounted) return;
    final imagePath = image.path;
    setState(() {
      _step = _firstType == null
          ? ScanStep.scanningFirst
          : ScanStep.scanningSecond;
      _scanningKind = ScanKind.dashboard;
      _activeImagePath = imagePath;
      _error = null;
    });

    try {
      final model = await _getModel();
      final scanner = AiScanner(apiKey: apiKey, model: model);
      final result = await scanner.scanDashboard(File(imagePath));
      final consumption = _toDouble(result['consumption']);
      final totalKm = _toInt(result['total_km']);
      final tripKm = _toDouble(result['trip_km']);

      if (!_hasDashboardData(
        consumption: consumption,
        totalKm: totalKm,
        tripKm: tripKm,
      )) {
        throw Exception(
          'Keine verwertbaren Werte erkannt. Fotografiere das Armaturenbrett gerade und ohne Spiegelungen.',
        );
      }
      if (!mounted) return;
      setState(() {
        _consumption = consumption ?? _consumption;
        _totalKm = totalKm ?? _totalKm;
        _tripKm = tripKm ?? _tripKm;
        if (_firstType == null) {
          _firstType = ScanKind.dashboard;
          _firstImagePath = imagePath;
          _step = ScanStep.chooseSecond;
        } else {
          _secondImagePath = imagePath;
          _step = ScanStep.review;
        }
        _scanningKind = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _friendlyError(error);
        _step = _firstType == null
            ? ScanStep.chooseFirst
            : ScanStep.chooseSecond;
        _scanningKind = null;
      });
    }
  }

  Future<void> _scanReceipt() async {
    final apiKey = await _getApiKey();
    if (!mounted) return;
    if (apiKey == null || apiKey.isEmpty) {
      setState(() {
        _error =
            'Hinterlege zuerst deinen OpenRouter API-Key in den Einstellungen.';
      });
      return;
    }

    final image = await _pickImage();
    if (image == null || !mounted) return;
    final imagePath = image.path;
    setState(() {
      _step = _firstType == null
          ? ScanStep.scanningFirst
          : ScanStep.scanningSecond;
      _scanningKind = ScanKind.receipt;
      _activeImagePath = imagePath;
      _error = null;
    });

    try {
      final model = await _getModel();
      final scanner = AiScanner(apiKey: apiKey, model: model);
      final result = await scanner.scanReceipt(File(imagePath));
      final parsedDate = tryParseAppDate(result['date']?.toString());
      final pricePerLiter = _toDouble(result['price_per_liter']);
      final totalCost = _toDouble(result['total_cost']);
      final liters = _toDouble(result['liters']);
      final scanDate = parsedDate == null
          ? null
          : normalizeAppDate(result['date']?.toString());

      if (!_hasReceiptData(
        pricePerLiter: pricePerLiter,
        totalCost: totalCost,
        liters: liters,
        scanDate: scanDate,
      )) {
        throw Exception(
          'Keine verwertbaren Werte erkannt. Fotografiere den gesamten Kassenzettel scharf und ohne Schatten.',
        );
      }
      if (!mounted) return;
      setState(() {
        _pricePerLiter = pricePerLiter ?? _pricePerLiter;
        _totalCost = totalCost ?? _totalCost;
        _liters = liters ?? _liters;
        _scanDate = scanDate ?? _scanDate;
        if (_firstType == null) {
          _firstType = ScanKind.receipt;
          _firstImagePath = imagePath;
          _step = ScanStep.chooseSecond;
        } else {
          _secondImagePath = imagePath;
          _step = ScanStep.review;
        }
        _scanningKind = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _friendlyError(error);
        _step = _firstType == null
            ? ScanStep.chooseFirst
            : ScanStep.chooseSecond;
        _scanningKind = null;
      });
    }
  }

  Future<void> _reviewAndSave() async {
    final log = FuelLog(
      date: _scanDate ?? DateFormat('yyyy-MM-dd').format(DateTime.now()),
      totalKm: _totalKm ?? 0,
      tripKm: _tripKm ?? 0,
      liters: _effectiveLiters ?? 0,
      costs: _totalCost ?? 0,
      euroPerLiter: _pricePerLiter ?? 0,
      consumptionBordcomputer: _consumption,
    );
    final sourceImage = _firstImagePath ?? _secondImagePath;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ManualEntryScreen(existingLog: log, sourceImagePath: sourceImage),
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Tankstopp gespeichert.')));
      Navigator.popUntil(context, (route) => route.isFirst);
    }
  }

  void _reset() {
    setState(() {
      _step = ScanStep.chooseFirst;
      _firstType = null;
      _scanningKind = null;
      _consumption = null;
      _totalKm = null;
      _tripKm = null;
      _pricePerLiter = null;
      _totalCost = null;
      _liters = null;
      _scanDate = null;
      _activeImagePath = null;
      _firstImagePath = null;
      _secondImagePath = null;
      _error = null;
    });
  }

  void _skip() {
    setState(() {
      _step = ScanStep.review;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Foto-Scan'),
        actions: [
          if (_step != ScanStep.chooseFirst)
            IconButton(
              icon: const Icon(Icons.restart_alt_rounded),
              onPressed: _isScanning ? null : _reset,
              tooltip: 'Scan neu starten',
            ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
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
                  _ScanProgress(current: _currentStepIndex),
                  const SizedBox(height: AppSpacing.xl),
                  if (_error != null) ...[
                    StatusBanner(
                      title: 'Scan nicht abgeschlossen',
                      message: _error!,
                      icon: Icons.error_outline_rounded,
                      isError: true,
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                  if (_isScanning)
                    _buildScanningState()
                  else if (_step == ScanStep.chooseFirst)
                    _buildFirstChoice()
                  else if (_step == ScanStep.chooseSecond)
                    _buildSecondChoice()
                  else
                    _buildReview(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFirstChoice() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageIntro(
          eyebrow: 'KI-Assistent',
          title: 'Womit möchtest du starten?',
          subtitle:
              'Scanne Armaturenbrett und Kassenzettel in beliebiger Reihenfolge.',
        ),
        const SizedBox(height: AppSpacing.xl),
        _ActionGrid(
          children: [
            ActionCard(
              icon: Icons.speed_rounded,
              title: 'Armaturenbrett',
              subtitle: 'Verbrauch, Kilometerstand und Trip',
              onTap: _scanDashboard,
              primary: true,
            ),
            ActionCard(
              icon: Icons.receipt_long_rounded,
              title: 'Kassenzettel',
              subtitle: 'Preis, Liter, Gesamtkosten und Datum',
              onTap: _scanReceipt,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const _GuidanceCard(),
        const SizedBox(height: AppSpacing.md),
        const StatusBanner(
          title: 'Datenschutz',
          message:
              'Das ausgewählte Foto wird zur Auswertung an das in den Einstellungen konfigurierte KI-Modell übertragen.',
          icon: Icons.shield_outlined,
        ),
      ],
    );
  }

  Widget _buildScanningState() {
    final kind = _scanningKind ?? ScanKind.dashboard;
    final imagePath = _activeImagePath;
    return Semantics(
      container: true,
      liveRegion: true,
      label: '${_kindLabel(kind)} wird analysiert. Bitte warten.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageIntro(
            eyebrow: 'Analyse läuft',
            title: '${_kindLabel(kind)} wird gelesen',
            subtitle:
                'Die KI sucht nach den relevanten Werten. Das dauert meist nur einen Moment.',
          ),
          const SizedBox(height: AppSpacing.xl),
          AppSurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (imagePath != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.medium),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ColoredBox(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerLowest,
                        child: Image.file(
                          File(imagePath),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.image_not_supported_outlined,
                            size: 44,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
                const LinearProgressIndicator(),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Werte werden erkannt …',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Lass die App geöffnet, bis die Prüfung abgeschlossen ist.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecondChoice() {
    final firstType = _firstType!;
    final nextType = firstType == ScanKind.dashboard
        ? ScanKind.receipt
        : ScanKind.dashboard;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageIntro(
          eyebrow: 'Erster Scan erledigt',
          title: '${_kindLabel(firstType)} erkannt',
          subtitle:
              'Ergänze jetzt das zweite Foto oder prüfe direkt die bisherigen Werte.',
        ),
        const SizedBox(height: AppSpacing.xl),
        _buildResultsCard(showMissing: false),
        const SizedBox(height: AppSpacing.xl),
        ActionCard(
          icon: nextType == ScanKind.dashboard
              ? Icons.speed_rounded
              : Icons.receipt_long_rounded,
          title: '${_kindLabel(nextType)} scannen',
          subtitle: nextType == ScanKind.dashboard
              ? 'Verbrauch, Kilometerstand und Trip ergänzen'
              : 'Preis, Liter, Gesamtkosten und Datum ergänzen',
          onTap: nextType == ScanKind.dashboard ? _scanDashboard : _scanReceipt,
          primary: true,
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          onPressed: _skip,
          icon: const Icon(Icons.arrow_forward_rounded),
          label: const Text('Ohne zweites Foto weiter'),
        ),
      ],
    );
  }

  Widget _buildReview() {
    final missing = _missingFields;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageIntro(
          eyebrow: 'Schritt 3 von 3',
          title: 'Erkannte Werte prüfen',
          subtitle: missing.isEmpty
              ? 'Alles Wesentliche wurde erkannt. Kontrolliere die Werte vor dem Speichern.'
              : 'Einige Angaben fehlen noch. Du kannst sie im nächsten Schritt ergänzen.',
        ),
        if (_firstImagePath != null || _secondImagePath != null) ...[
          const SizedBox(height: AppSpacing.xl),
          _ImageGrid(
            images: [
              if (_firstImagePath != null)
                (_firstImagePath!, _kindLabel(_firstType!)),
              if (_secondImagePath != null)
                (
                  _secondImagePath!,
                  _kindLabel(
                    _firstType == ScanKind.dashboard
                        ? ScanKind.receipt
                        : ScanKind.dashboard,
                  ),
                ),
            ],
          ),
        ],
        if (missing.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          _WarningBanner(message: 'Noch zu ergänzen: ${missing.join(', ')}.'),
        ],
        const SizedBox(height: AppSpacing.md),
        _buildResultsCard(showMissing: true),
        const SizedBox(height: AppSpacing.xl),
        FilledButton.icon(
          onPressed: _reviewAndSave,
          icon: Icon(
            missing.isEmpty
                ? Icons.fact_check_rounded
                : Icons.edit_note_rounded,
          ),
          label: Text(
            missing.isEmpty
                ? 'Prüfen und speichern'
                : 'Fehlende Angaben ergänzen',
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextButton.icon(
          onPressed: _reset,
          icon: const Icon(Icons.restart_alt_rounded),
          label: const Text('Fotos neu scannen'),
        ),
      ],
    );
  }

  Widget _buildResultsCard({required bool showMissing}) {
    final effectiveLiters = _effectiveLiters;
    final rows = <_ResultValue>[
      _ResultValue(
        icon: Icons.calendar_month_outlined,
        label: 'Datum',
        value: _scanDate == null
            ? (showMissing ? 'Heute (Vorgabe)' : null)
            : formatAppDate(_scanDate),
      ),
      _ResultValue(
        icon: Icons.speed_rounded,
        label: 'Kilometerstand',
        value: _totalKm == null ? null : '$_totalKm km',
      ),
      _ResultValue(
        icon: Icons.alt_route_rounded,
        label: 'Fahrstrecke',
        value: _tripKm == null ? null : '${_formatNumber(_tripKm!, 1)} km',
      ),
      _ResultValue(
        icon: Icons.water_drop_outlined,
        label: _liters == null && effectiveLiters != null
            ? 'Getankte Menge (berechnet)'
            : 'Getankte Menge',
        value: effectiveLiters == null
            ? null
            : '${_formatNumber(effectiveLiters, 2)} L',
      ),
      _ResultValue(
        icon: Icons.payments_outlined,
        label: 'Gesamtkosten',
        value: _totalCost == null ? null : '${_formatNumber(_totalCost!, 2)} €',
      ),
      _ResultValue(
        icon: Icons.sell_outlined,
        label: 'Preis pro Liter',
        value: _pricePerLiter == null
            ? null
            : '${_formatNumber(_pricePerLiter!, 3)} €/L',
      ),
      if (_consumption != null)
        _ResultValue(
          icon: Icons.monitor_heart_outlined,
          label: 'Bordcomputer-Verbrauch',
          value: '${_formatNumber(_consumption!, 1)} l/100 km',
        ),
    ];
    final visibleRows = showMissing
        ? rows
        : rows.where((row) => row.value != null).toList();

    return AppSurfaceCard(
      semanticLabel: 'Erkannte Scan-Werte',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(
            title: 'Erkannte Daten',
            subtitle:
                'Automatisch gelesene Werte können später bearbeitet werden.',
          ),
          const SizedBox(height: AppSpacing.sm),
          for (var index = 0; index < visibleRows.length; index++) ...[
            _ResultRow(data: visibleRows[index]),
            if (index != visibleRows.length - 1) const Divider(),
          ],
        ],
      ),
    );
  }
}

class _ScanProgress extends StatelessWidget {
  const _ScanProgress({required this.current});

  final int current;

  static const _labels = ['Erstes Foto', 'Ergänzen', 'Prüfen'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: 'Schritt ${current + 1} von 3: ${_labels[current]}',
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final compact = constraints.maxWidth < 420 || textScale > 1.3;
            if (compact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Schritt ${current + 1} von 3 · ${_labels[current]}',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  LinearProgressIndicator(value: (current + 1) / 3),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var index = 0; index < _labels.length; index++)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: index == 0 ? 0 : AppSpacing.xxs,
                        right: index == _labels.length - 1 ? 0 : AppSpacing.xxs,
                      ),
                      child: Column(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            height: 6,
                            decoration: BoxDecoration(
                              color: index <= current
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(
                                AppRadii.pill,
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            _labels[index],
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: index == current
                                  ? theme.colorScheme.primary
                                  : index < current
                                  ? theme.colorScheme.onSurface
                                  : theme.colorScheme.onSurfaceVariant,
                              fontWeight: index == current
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ActionGrid extends StatelessWidget {
  const _ActionGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final useColumns = constraints.maxWidth >= 680 && textScale <= 1.25;
        final width = useColumns
            ? (constraints.maxWidth - AppSpacing.md) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.sm,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

class _GuidanceCard extends StatelessWidget {
  const _GuidanceCard();

  @override
  Widget build(BuildContext context) {
    return const AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: 'So klappt der Scan',
            subtitle:
                'Ein ruhiges, vollständiges Bild liefert die besten Werte.',
          ),
          SizedBox(height: AppSpacing.md),
          _GuidanceRow(
            icon: Icons.light_mode_outlined,
            text: 'Gut ausleuchten und Spiegelungen vermeiden.',
          ),
          SizedBox(height: AppSpacing.sm),
          _GuidanceRow(
            icon: Icons.center_focus_strong_rounded,
            text: 'Alle Zahlen vollständig und scharf ins Bild nehmen.',
          ),
          SizedBox(height: AppSpacing.sm),
          _GuidanceRow(
            icon: Icons.crop_free_rounded,
            text: 'Kamera möglichst gerade über Anzeige oder Beleg halten.',
          ),
        ],
      ),
    );
  }
}

class _GuidanceRow extends StatelessWidget {
  const _GuidanceRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: Theme.of(context).colorScheme.secondary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text)),
      ],
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, color: theme.colorScheme.primary, size: 28),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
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
        const SizedBox(width: AppSpacing.sm),
        Icon(
          Icons.arrow_forward_rounded,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.secondary;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadii.medium),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: accent),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Angaben fehlen',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(message),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultValue {
  const _ResultValue({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String? value;
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.data});

  final _ResultValue data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final missing = data.value == null;
    return Semantics(
      label: '${data.label}: ${data.value ?? 'fehlt'}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final stacked = constraints.maxWidth < 380 || textScale > 1.3;
            final label = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  data.icon,
                  size: 20,
                  color: missing
                      ? theme.colorScheme.secondary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    data.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            );
            final value = Text(
              data.value ?? 'Fehlt',
              textAlign: stacked ? TextAlign.start : TextAlign.end,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: missing ? theme.colorScheme.secondary : null,
                fontWeight: FontWeight.w800,
              ),
            );
            if (stacked) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: AppSpacing.xs),
                  Padding(
                    padding: const EdgeInsets.only(left: 32),
                    child: value,
                  ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: AppSpacing.md),
                Flexible(child: value),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ImageGrid extends StatelessWidget {
  const _ImageGrid({required this.images});

  final List<(String, String)> images;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final useColumns = constraints.maxWidth >= 560 && textScale <= 1.3;
        final width = useColumns
            ? (constraints.maxWidth - AppSpacing.sm) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final image in images)
              SizedBox(
                width: width,
                child: _ScanThumbnail(path: image.$1, label: image.$2),
              ),
          ],
        );
      },
    );
  }
}

class _ScanThumbnail extends StatelessWidget {
  const _ScanThumbnail({required this.path, required this.label});

  final String path;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSurfaceCard(
      padding: EdgeInsets.zero,
      semanticLabel: 'Scan-Foto $label',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.large - 1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 8,
              child: ColoredBox(
                color: theme.colorScheme.surfaceContainerLowest,
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.broken_image_outlined,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Text(label, style: theme.textTheme.labelLarge),
            ),
          ],
        ),
      ),
    );
  }
}
