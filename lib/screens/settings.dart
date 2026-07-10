import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/fuel_log.dart';
import '../services/fuel_log_repository.dart';
import '../services/import_service.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.isActive = true, this.onDataChanged});

  final bool isActive;
  final VoidCallback? onDataChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _defaultModel = 'google/gemini-3-flash-preview';
  static const _storageChannel = MethodChannel('dieseldusel/storage');

  static const _demoHeaders = [
    'Datum',
    'Gesamt-km',
    'Trip-km',
    'Liter',
    'Kosten',
    'EUR/Liter',
    'Verbrauch Bordcomputer',
    'Notiz',
  ];

  static const _demoRow = [
    '2026-03-08',
    '155923',
    '768.6',
    '59.31',
    '119.75',
    '2.019',
    '7.3',
    'Shell Kaiserslautern',
  ];

  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _apiKeyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _repository = FuelLogRepository();
  final _importService = const ImportService();

  bool _isLoading = true;
  bool _savingSettings = false;
  bool _savingImagePreference = false;
  bool _showApiKey = false;
  bool _saveScanImages = false;
  bool _importing = false;
  bool _exportingCsv = false;
  bool _exportingJson = false;
  bool _clearing = false;
  bool _checkingUpdate = false;

  String? _loadError;
  String _appVersion = '';
  String _buildNumber = '';
  UpdateCheckResult? _lastUpdateResult;
  _OperationNotice? _dataNotice;

  bool get _dataOperationRunning =>
      _importing || _exportingCsv || _exportingJson || _clearing;

  @override
  void initState() {
    super.initState();
    _loadInitialState();
  }

  Future<void> _loadInitialState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      PackageInfo? packageInfo;
      try {
        packageInfo = await PackageInfo.fromPlatform();
      } catch (_) {
        // Settings remain usable even when platform metadata is unavailable.
      }

      if (!mounted) return;
      _nameCtrl.text = prefs.getString('user_name') ?? '';
      _apiKeyCtrl.text = prefs.getString('openrouter_api_key') ?? '';
      _modelCtrl.text = prefs.getString('openrouter_model') ?? _defaultModel;
      setState(() {
        _saveScanImages = prefs.getBool('save_scan_images') ?? false;
        _appVersion = packageInfo?.version ?? '';
        _buildNumber = packageInfo?.buildNumber ?? '';
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError =
            'Die gespeicherten Einstellungen konnten nicht geladen werden.';
        _isLoading = false;
      });
    }
  }

  Future<void> _saveSettings() async {
    if (_savingSettings || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _savingSettings = true);

    final model = _modelCtrl.text.trim().isEmpty
        ? _defaultModel
        : _modelCtrl.text.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      final results = await Future.wait([
        prefs.setString('user_name', _nameCtrl.text.trim()),
        prefs.setString('openrouter_api_key', _apiKeyCtrl.text.trim()),
        prefs.setString('openrouter_model', model),
        prefs.setBool('save_scan_images', _saveScanImages),
      ]);
      if (results.any((saved) => !saved)) {
        throw StateError('Einstellung konnte nicht gespeichert werden.');
      }

      if (!mounted) return;
      _modelCtrl.text = model;
      _showMessage('Einstellungen gespeichert');
    } catch (error) {
      if (!mounted) return;
      _showMessage('Speichern fehlgeschlagen: $error', isError: true);
    } finally {
      if (mounted) setState(() => _savingSettings = false);
    }
  }

  Future<void> _setSaveScanImages(bool value) async {
    if (_savingImagePreference) return;
    final previousValue = _saveScanImages;
    setState(() {
      _saveScanImages = value;
      _savingImagePreference = true;
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setBool('save_scan_images', value);
      if (!saved) throw StateError('Einstellung wurde nicht übernommen.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _saveScanImages = previousValue);
      _showMessage('Bild-Einstellung fehlgeschlagen: $error', isError: true);
    } finally {
      if (mounted) setState(() => _savingImagePreference = false);
    }
  }

  Future<void> _importData() async {
    if (_dataOperationRunning) return;

    try {
      final selection = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['csv', 'txt', 'xls', 'xlsx', 'json'],
      );
      if (selection == null || selection.files.isEmpty) return;

      final path = selection.files.single.path;
      if (path == null) {
        _setDataNotice(
          const _OperationNotice(
            title: 'Import nicht möglich',
            message:
                'Auf die ausgewählte Datei konnte nicht zugegriffen werden.',
            isError: true,
          ),
        );
        return;
      }

      setState(() {
        _importing = true;
        _dataNotice = null;
      });

      final parseResult = await _importService.parseFile(File(path));
      if (parseResult.logs.isEmpty) {
        _setDataNotice(
          _OperationNotice(
            title: 'Keine Einträge importiert',
            message: parseResult.skippedRows > 0
                ? '${parseResult.skippedRows} Zeilen waren unvollständig oder ungültig.'
                : 'Die Datei enthält keine erkennbaren Tankstopps.',
            isError: true,
          ),
        );
        return;
      }

      await _repository.insertLogs(parseResult.logs);
      if (!mounted) return;

      final imported = parseResult.logs.length;
      final skipped = parseResult.skippedRows;
      final summary =
          '$imported ${imported == 1 ? "Eintrag" : "Einträge"} '
          'importiert${skipped > 0 ? ", $skipped übersprungen" : ""}.';
      _setDataNotice(
        _OperationNotice(title: 'Import abgeschlossen', message: summary),
      );
      _showMessage(summary);
      widget.onDataChanged?.call();
    } catch (error) {
      if (!mounted) return;
      _setDataNotice(
        _OperationNotice(
          title: 'Import fehlgeschlagen',
          message: _readableError(error),
          isError: true,
        ),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _exportCsvToDownloads() async {
    if (_dataOperationRunning) return;
    setState(() {
      _exportingCsv = true;
      _dataNotice = null;
    });

    try {
      final logs = await _repository.getAllLogs();
      if (logs.isEmpty) {
        _setDataNotice(
          const _OperationNotice(
            title: 'Noch keine Daten',
            message: 'Lege zuerst einen Tankstopp an, bevor du exportierst.',
            isError: true,
          ),
        );
        return;
      }

      final buffer = StringBuffer()..writeln(FuelLog.csvHeader());
      for (final log in logs) {
        buffer.writeln(log.toCsvRow());
      }

      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .substring(0, 19);
      final filename = 'dieseldusel_$timestamp.csv';
      final savedPath = await _storageChannel.invokeMethod<String>(
        'saveToDownloads',
        {'filename': filename, 'content': buffer.toString()},
      );

      if (!mounted) return;
      final destination = savedPath?.trim().isNotEmpty == true
          ? savedPath!
          : 'Downloads/$filename';
      _setDataNotice(
        _OperationNotice(title: 'CSV gespeichert', message: destination),
      );
      _showMessage('CSV im Download-Ordner gespeichert');
    } on PlatformException catch (error) {
      if (!mounted) return;
      _setDataNotice(
        _OperationNotice(
          title: 'Export fehlgeschlagen',
          message: error.message ?? 'Android konnte die Datei nicht speichern.',
          isError: true,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _setDataNotice(
        _OperationNotice(
          title: 'Export fehlgeschlagen',
          message: _readableError(error),
          isError: true,
        ),
      );
    } finally {
      if (mounted) setState(() => _exportingCsv = false);
    }
  }

  Future<void> _exportJson() async {
    if (_dataOperationRunning) return;
    setState(() {
      _exportingJson = true;
      _dataNotice = null;
    });

    try {
      final logs = await _repository.getAllLogs();
      if (logs.isEmpty) {
        _setDataNotice(
          const _OperationNotice(
            title: 'Noch keine Daten',
            message:
                'Lege zuerst einen Tankstopp an, bevor du ein Backup erstellst.',
            isError: true,
          ),
        );
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('user_name')?.trim();
      final jsonData = jsonEncode({
        'version': 1,
        'exported_at': DateTime.now().toIso8601String(),
        'entries': logs.map((log) => log.toBackupMap()).toList(),
      });

      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/dieseldusel_backup.json');
      await file.writeAsString(jsonData);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject:
              'DieselDusel Backup - ${name?.isNotEmpty == true ? name : "DieselDusel"}',
        ),
      );

      if (!mounted) return;
      _setDataNotice(
        const _OperationNotice(
          title: 'Backup vorbereitet',
          message: 'Die JSON-Datei wurde an das Teilen-Menü übergeben.',
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _setDataNotice(
        _OperationNotice(
          title: 'Backup fehlgeschlagen',
          message: _readableError(error),
          isError: true,
        ),
      );
    } finally {
      if (mounted) setState(() => _exportingJson = false);
    }
  }

  Future<void> _clearData() async {
    if (_dataOperationRunning) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(Icons.delete_forever_rounded, color: scheme.error),
          title: const Text('Alle Fahrten löschen?'),
          content: const Text(
            'Alle Fahrtenbuch-Einträge werden unwiderruflich gelöscht. '
            'Exportiere vorher ein Backup, wenn du die Daten behalten möchtest.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.delete_forever_rounded),
              label: const Text('Alles löschen'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _clearing = true;
      _dataNotice = null;
    });
    try {
      await _repository.clearAll();
      if (!mounted) return;
      _setDataNotice(
        const _OperationNotice(
          title: 'Daten gelöscht',
          message: 'Alle Fahrtenbuch-Einträge wurden entfernt.',
        ),
      );
      _showMessage('Alle Fahrten gelöscht');
      widget.onDataChanged?.call();
    } catch (error) {
      if (!mounted) return;
      _setDataNotice(
        _OperationNotice(
          title: 'Löschen fehlgeschlagen',
          message: _readableError(error),
          isError: true,
        ),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() {
      _checkingUpdate = true;
      _lastUpdateResult = null;
    });

    final result = await AppUpdater.checkForUpdate();
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      _lastUpdateResult = result;
    });

    if (result.status == UpdateCheckStatus.updateAvailable &&
        result.update != null &&
        widget.isActive &&
        ModalRoute.of(context)?.isCurrent == true) {
      await AppUpdater.showUpdateDialog(
        context,
        result.update!,
        canShow: () =>
            mounted &&
            widget.isActive &&
            ModalRoute.of(context)?.isCurrent == true,
      );
    }
  }

  void _setDataNotice(_OperationNotice notice) {
    if (mounted) setState(() => _dataNotice = notice);
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        showCloseIcon: true,
        backgroundColor: isError
            ? Theme.of(context).colorScheme.errorContainer
            : null,
      ),
    );
  }

  String _readableError(Object error) {
    if (error is FormatException) return error.message;
    if (error is UnsupportedError) return error.message ?? error.toString();
    return error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
  }

  String? _validateApiKey(String? value) {
    final key = value?.trim() ?? '';
    if (key.contains(RegExp(r'\s'))) {
      return 'Der API-Key darf keine Leerzeichen enthalten.';
    }
    return null;
  }

  String? _validateModel(String? value) {
    final model = value?.trim() ?? '';
    if (model.isNotEmpty && model.contains(RegExp(r'\s'))) {
      return 'Die Modell-ID darf keine Leerzeichen enthalten.';
    }
    return null;
  }

  Widget _buildUpdateStatus() {
    final result = _lastUpdateResult;
    if (result == null) return const SizedBox.shrink();

    switch (result.status) {
      case UpdateCheckStatus.upToDate:
        return StatusBanner(
          title: 'App ist aktuell',
          message:
              'Version ${result.latestVersion ?? _appVersion} ist installiert.',
          icon: Icons.verified_rounded,
        );
      case UpdateCheckStatus.updateAvailable:
        return StatusBanner(
          title: 'Update verfügbar',
          message: 'Version ${result.latestVersion} kann installiert werden.',
          icon: Icons.system_update_rounded,
        );
      case UpdateCheckStatus.networkError:
        return StatusBanner(
          title: 'Update-Prüfung nicht möglich',
          message: result.errorMessage ?? 'Keine Verbindung zu GitHub.',
          icon: Icons.wifi_off_rounded,
          isError: true,
        );
      case UpdateCheckStatus.noRelease:
        return StatusBanner(
          title: 'Kein Update gefunden',
          message: result.errorMessage ?? 'Es ist noch kein Release verfügbar.',
          icon: Icons.info_outline_rounded,
        );
    }
  }

  Future<void> _showImportGuide() {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final height = MediaQuery.sizeOf(sheetContext).height * 0.76;
        return SafeArea(
          child: SizedBox(
            height: height,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.xs,
                AppSpacing.page,
                AppSpacing.xxl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Importformat', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'CSV, TXT, XLS, XLSX und DieselDusel-JSON-Backups werden unterstützt. Tabellendateien dürfen die folgenden Spaltennamen enthalten.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  for (var index = 0; index < _demoHeaders.length; index++) ...[
                    _ImportExampleRow(
                      label: _demoHeaders[index],
                      value: _demoRow[index],
                    ),
                    if (index != _demoHeaders.length - 1)
                      const Divider(height: AppSpacing.lg),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  StatusBanner(
                    title: 'Tipp',
                    message:
                        'Dezimalwerte können mit Punkt oder Komma geschrieben werden. Ungültige Zeilen werden übersprungen und nach dem Import gemeldet.',
                    icon: Icons.lightbulb_outline_rounded,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inputsEnabled = !_isLoading && !_savingSettings;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.lg,
            AppSpacing.page,
            AppSpacing.xxl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const PageIntro(
                      eyebrow: 'App & Daten',
                      title: 'Einstellungen',
                      subtitle:
                          'Passe Scan, Speicherverhalten und Backups an deinen Alltag an.',
                    ),
                    if (_isLoading) ...[
                      const SizedBox(height: AppSpacing.lg),
                      const LinearProgressIndicator(),
                    ],
                    if (_loadError != null) ...[
                      const SizedBox(height: AppSpacing.lg),
                      StatusBanner(
                        title: 'Einstellungen nicht geladen',
                        message: _loadError!,
                        icon: Icons.sync_problem_rounded,
                        isError: true,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'Profil',
                      subtitle: 'Optionaler Name für geteilte Backups',
                      children: [
                        TextFormField(
                          controller: _nameCtrl,
                          enabled: inputsEnabled,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.name],
                          decoration: const InputDecoration(
                            labelText: 'Name',
                            hintText: 'z. B. Alex',
                            prefixIcon: Icon(Icons.person_outline_rounded),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'KI-Scan',
                      subtitle: 'OpenRouter-Zugang für die Belegerkennung',
                      children: [
                        TextFormField(
                          controller: _apiKeyCtrl,
                          enabled: inputsEnabled,
                          obscureText: !_showApiKey,
                          enableSuggestions: false,
                          autocorrect: false,
                          keyboardType: TextInputType.visiblePassword,
                          textInputAction: TextInputAction.next,
                          validator: _validateApiKey,
                          decoration: InputDecoration(
                            labelText: 'OpenRouter API-Key',
                            hintText: 'sk-or-v1-…',
                            prefixIcon: const Icon(Icons.key_rounded),
                            suffixIcon: IconButton(
                              tooltip: _showApiKey
                                  ? 'API-Key verbergen'
                                  : 'API-Key anzeigen',
                              onPressed: inputsEnabled
                                  ? () => setState(
                                      () => _showApiKey = !_showApiKey,
                                    )
                                  : null,
                              icon: Icon(
                                _showApiKey
                                    ? Icons.visibility_off_rounded
                                    : Icons.visibility_rounded,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        TextFormField(
                          controller: _modelCtrl,
                          enabled: inputsEnabled,
                          autocorrect: false,
                          textInputAction: TextInputAction.done,
                          validator: _validateModel,
                          onFieldSubmitted: (_) => _saveSettings(),
                          decoration: const InputDecoration(
                            labelText: 'Modell-ID',
                            hintText: _defaultModel,
                            prefixIcon: Icon(Icons.smart_toy_outlined),
                            helperText:
                                'Leer lassen, um das Standardmodell zu verwenden.',
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _InlineHint(
                          icon: Icons.lock_outline_rounded,
                          text:
                              'Der Key bleibt auf diesem Gerät und wird nur für deine Scan-Anfragen verwendet.',
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'Scan-Fotos',
                      subtitle:
                          'Bestimme, was nach dem Auslesen gespeichert bleibt',
                      children: [
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          value: _saveScanImages,
                          onChanged: _isLoading || _savingImagePreference
                              ? null
                              : _setSaveScanImages,
                          secondary: Icon(
                            Icons.photo_camera_outlined,
                            color: scheme.secondary,
                          ),
                          title: const Text('Fotos am Eintrag behalten'),
                          subtitle: const Text(
                            'Beleg- und Cockpitbilder bleiben für eine spätere Kontrolle verfügbar.',
                          ),
                        ),
                        if (_savingImagePreference) ...[
                          const SizedBox(height: AppSpacing.xs),
                          const LinearProgressIndicator(),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: inputsEnabled ? _saveSettings : null,
                        icon: _savingSettings
                            ? const SizedBox.square(
                                dimension: 19,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(
                          _savingSettings
                              ? 'Wird gespeichert …'
                              : 'Einstellungen speichern',
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'Daten & Backup',
                      subtitle: 'Exportieren, übertragen oder wiederherstellen',
                      children: [
                        _SettingsActionTile(
                          icon: Icons.download_rounded,
                          title: 'CSV in Downloads speichern',
                          subtitle:
                              'Für Tabellenprogramme und eigene Auswertungen',
                          enabled: !_dataOperationRunning,
                          busy: _exportingCsv,
                          onTap: _exportCsvToDownloads,
                        ),
                        const Divider(height: AppSpacing.lg),
                        _SettingsActionTile(
                          icon: Icons.upload_file_rounded,
                          title: 'Daten importieren',
                          subtitle: 'CSV, TXT, XLS, XLSX oder JSON auswählen',
                          enabled: !_dataOperationRunning,
                          busy: _importing,
                          onTap: _importData,
                        ),
                        const Divider(height: AppSpacing.lg),
                        _SettingsActionTile(
                          icon: Icons.ios_share_rounded,
                          title: 'JSON-Backup teilen',
                          subtitle:
                              'Fahrtenbuch-Daten ohne Scan-Fotos weitergeben',
                          enabled: !_dataOperationRunning,
                          busy: _exportingJson,
                          onTap: _exportJson,
                        ),
                        const Divider(height: AppSpacing.lg),
                        _SettingsActionTile(
                          icon: Icons.table_chart_outlined,
                          title: 'Importformat ansehen',
                          subtitle: 'Spaltennamen und eine Beispielzeile',
                          onTap: _showImportGuide,
                        ),
                        if (_dataNotice != null) ...[
                          const SizedBox(height: AppSpacing.lg),
                          StatusBanner(
                            title: _dataNotice!.title,
                            message: _dataNotice!.message,
                            icon: _dataNotice!.isError
                                ? Icons.error_outline_rounded
                                : Icons.check_circle_outline_rounded,
                            isError: _dataNotice!.isError,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'Über DieselDusel',
                      subtitle: 'Version und Aktualisierungen',
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.medium,
                                ),
                              ),
                              child: Icon(
                                Icons.local_gas_station_rounded,
                                color: scheme.primary,
                                size: 28,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'DieselDusel',
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  Text(
                                    'Fahrtenbuch & Tankkosten',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        const Divider(),
                        const SizedBox(height: AppSpacing.xs),
                        AppDataRow(
                          label: 'Installierte Version',
                          value: _appVersion.isEmpty ? '–' : 'v$_appVersion',
                          icon: Icons.apps_rounded,
                        ),
                        if (_buildNumber.isNotEmpty)
                          AppDataRow(
                            label: 'Build',
                            value: _buildNumber,
                            icon: Icons.tag_rounded,
                          ),
                        AppDataRow(
                          label: 'Neueste Version',
                          value: _lastUpdateResult?.latestVersion == null
                              ? '–'
                              : 'v${_lastUpdateResult!.latestVersion}',
                          icon: Icons.new_releases_outlined,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        _SettingsActionTile(
                          icon: Icons.system_update_rounded,
                          title: 'Nach Updates suchen',
                          subtitle: 'Prüft das neueste Release auf GitHub',
                          enabled: !_checkingUpdate,
                          busy: _checkingUpdate,
                          onTap: _checkForUpdate,
                        ),
                        if (_lastUpdateResult != null) ...[
                          const SizedBox(height: AppSpacing.md),
                          _buildUpdateStatus(),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'Gefahrenzone',
                      subtitle:
                          'Diese Aktion lässt sich nicht rückgängig machen',
                      children: [
                        _SettingsActionTile(
                          icon: Icons.delete_forever_rounded,
                          title: 'Alle Fahrten löschen',
                          subtitle: 'Entfernt das komplette Fahrtenbuch',
                          enabled: !_dataOperationRunning,
                          busy: _clearing,
                          destructive: true,
                          onTap: _clearData,
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsActionTile extends StatelessWidget {
  const _SettingsActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.enabled = true,
    this.busy = false,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Future<void> Function() onTap;
  final bool enabled;
  final bool busy;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = destructive ? scheme.error : scheme.primary;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: enabled,
      onTap: enabled ? onTap : null,
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadii.small),
        ),
        child: Icon(icon, color: accent, size: 23),
      ),
      title: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          color: destructive ? scheme.error : null,
        ),
      ),
      subtitle: Text(subtitle),
      trailing: busy
          ? const SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
    );
  }
}

class _InlineHint extends StatelessWidget {
  const _InlineHint({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _ImportExampleRow extends StatelessWidget {
  const _ImportExampleRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(AppRadii.small),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OperationNotice {
  const _OperationNotice({
    required this.title,
    required this.message,
    this.isError = false,
  });

  final String title;
  final String message;
  final bool isError;
}
