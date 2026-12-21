import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../services/ai_scanner.dart';
import '../services/fuel_log_repository.dart';
import '../services/import_service.dart';
import '../services/logbook_backup.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/import_preview.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.book,
    required this.repository,
    required this.onRefresh,
    this.isActive = true,
    this.scanSettingsKey,
    this.backupKey,
  });

  final bool isActive;
  final Key? scanSettingsKey;
  final Key? backupKey;
  final Logbook book;
  final FuelLogRepository repository;
  final Future<void> Function() onRefresh;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _DataAction { import, csv, json, share, clear }

class _SettingsScreenState extends State<SettingsScreen> {
  static final _demoHeaders = FuelLog.csvHeader().split(';');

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

  bool _isLoading = true;
  bool _savingSettings = false;
  bool _savingImagePreference = false;
  bool _showApiKey = false;
  bool _saveScanImages = false;
  _DataAction? _busy;
  bool _checkingUpdate = false;

  String? _loadError;
  String _appVersion = '';
  String _buildNumber = '';
  UpdateCheckResult? _lastUpdateResult;
  _OperationNotice? _dataNotice;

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
      _modelCtrl.text =
          prefs.getString('openrouter_model') ?? AiScanner.defaultModel;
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
        ? AiScanner.defaultModel
        : _modelCtrl.text.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      final results = await Future.wait([
        prefs.setString('user_name', _nameCtrl.text.trim()),
        prefs.setString('openrouter_api_key', _apiKeyCtrl.text.trim()),
        prefs.setString('openrouter_model', model),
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

  Future<void> _runDataAction(_DataAction action) async {
    if (_busy != null) return;
    setState(() {
      _busy = action;
      _dataNotice = null;
    });
    try {
      final result = await switch (action) {
        _DataAction.import => _importData(),
        _DataAction.clear => _clearData(),
        _ => _export(action),
      };
      if (!mounted || result == null) return;
      setState(() => _dataNotice = result);
      _showMessage(result.title);
    } catch (error) {
      if (!mounted) return;
      final notice = _OperationNotice(
        title: switch (action) {
          _DataAction.import => 'Import fehlgeschlagen',
          _DataAction.clear => 'Löschen fehlgeschlagen',
          _ => 'Export fehlgeschlagen',
        },
        message: _readableError(error),
        isError: true,
      );
      setState(() => _dataNotice = notice);
      _showMessage(notice.title, isError: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<_OperationNotice?> _importData() async {
    final selection = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'txt', 'xls', 'xlsx', 'json'],
    );
    if (!mounted || selection == null || selection.files.isEmpty) return null;
    final file = selection.files.single;
    final path = file.path;
    if (path == null) {
      throw const FileSystemException('Die Datei lässt sich nicht öffnen.');
    }

    final parsed = await const ImportService().parseFile(File(path));
    final preview = await widget.repository.previewImport(parsed.logs);
    if (!mounted || !widget.isActive) return null;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) =>
          ImportPreview(filename: file.name, parsed: parsed, plan: preview),
    );
    if (!mounted || confirmed != true || preview.newCount == 0) return null;

    final result = await widget.repository.importLogs(parsed.logs);
    if (result.newCount > 0) await widget.onRefresh();
    return _OperationNotice(
      title: result.newCount == 1
          ? '1 Eintrag ergänzt'
          : '${result.newCount} Einträge ergänzt',
      message: [
        '${result.existingCount} schon vorhanden',
        if (parsed.skippedRows > 0) '${parsed.skippedRows} ungültig',
        if (result.incompleteCount > 0)
          '${result.incompleteCount} ohne Auswertung',
      ].join(' · '),
    );
  }

  Future<_OperationNotice> _export(_DataAction action) async {
    final logs = await widget.repository.getAllLogs();
    if (logs.isEmpty) {
      throw StateError('Das Fahrtenbuch ist leer.');
    }

    final csv = action == _DataAction.csv;
    final backup = csv ? LogbookBackup.csv(logs) : LogbookBackup.json(logs);
    if (action == _DataAction.share) {
      final prefs = await SharedPreferences.getInstance();
      await backup.share(prefs.getString('user_name'));
      return const _OperationNotice(
        title: 'Backup vorbereitet',
        message: 'Die JSON-Datei wurde an das Teilen-Menü übergeben.',
      );
    }
    final path = await backup.saveToDownloads();
    return _OperationNotice(
      title: csv ? 'CSV gespeichert' : 'JSON-Backup gespeichert',
      message: path,
    );
  }

  Future<_OperationNotice?> _clearData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          scrollable: true,
          icon: Icon(Icons.delete_forever_rounded, color: scheme.error),
          title: const Text('Alle Fahrten löschen?'),
          content: const Text(
            'Alle Einträge und gespeicherten Scan-Fotos gehen dauerhaft verloren. '
            'CSV- und JSON-Backups enthalten keine Fotos.',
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
    if (confirmed != true || !mounted) return null;
    await widget.repository.clearAll();
    await widget.onRefresh();
    return const _OperationNotice(
      title: 'Fahrtenbuch geleert',
      message: 'Alle Einträge wurden entfernt.',
    );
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
    if (error is PlatformException) return error.message ?? error.code;
    if (error is FileSystemException) return error.message;
    if (error is StateError) return error.message.toString();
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

  Widget _dataTile(
    _DataAction action, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return _SettingsActionTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      enabled:
          _busy == null &&
          (action == _DataAction.import || widget.book.logs.isNotEmpty),
      busy: _busy == action,
      destructive: action == _DataAction.clear,
      onTap: () => _runDataAction(action),
    );
  }

  Widget _buildBackups() {
    final count = widget.book.logs.length;
    return SettingsSection(
      key: widget.backupKey,
      title: 'Daten & Backup',
      subtitle: widget.book.hasError
          ? 'Fahrtenbuch nicht verfügbar'
          : widget.book.isLoading
          ? 'Fahrtenbuch wird geladen'
          : count == 1
          ? '1 Eintrag auf diesem Gerät'
          : '$count Einträge auf diesem Gerät',
      children: [
        _dataTile(
          _DataAction.import,
          icon: Icons.playlist_add_rounded,
          title: 'Daten importieren',
          subtitle: 'Datei vor dem Import prüfen',
        ),
        const Divider(height: AppSpacing.lg),
        _dataTile(
          _DataAction.json,
          icon: Icons.save_alt_rounded,
          title: 'JSON-Backup speichern',
          subtitle: 'In Downloads, ohne Fotos',
        ),
        const Divider(height: AppSpacing.lg),
        _dataTile(
          _DataAction.csv,
          icon: Icons.table_view_outlined,
          title: 'CSV speichern',
          subtitle: 'In Downloads als Tabelle',
        ),
        const Divider(height: AppSpacing.lg),
        _dataTile(
          _DataAction.share,
          icon: Icons.ios_share_rounded,
          title: 'JSON-Backup teilen',
          subtitle: 'Ohne Fotos und Einstellungen',
        ),
        if (_dataNotice case final notice?) ...[
          const SizedBox(height: AppSpacing.md),
          StatusBanner(
            title: notice.title,
            message: notice.message,
            icon: notice.isError
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            isError: notice.isError,
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        TextButton.icon(
          onPressed: _showImportGuide,
          icon: const Icon(Icons.help_outline_rounded),
          label: const Text('Importformat ansehen'),
        ),
      ],
    );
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
                    'Du kannst CSV, TXT, XLS, XLSX und JSON-Backups aus DieselDusel einlesen. So sieht eine Zeile in der Tabelle aus.',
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
                        'Dezimalzahlen dürfen einen Punkt oder ein Komma haben. In der Vorschau siehst du vor dem Speichern, welche Zeilen neu, schon vorhanden oder ungültig sind.',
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
    final inputsEnabled = !_isLoading && _loadError == null && !_savingSettings;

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
                    const PageIntro(title: 'Einstellungen'),
                    const SizedBox(height: AppSpacing.lg),
                    _buildBackups(),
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
                      key: widget.scanSettingsKey,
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
                            hintText: AiScanner.defaultModel,
                            prefixIcon: Icon(Icons.smart_toy_outlined),
                            helperText: 'Leer lassen für das Standardmodell',
                            helperMaxLines: 3,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _InlineHint(
                          icon: Icons.lock_outline_rounded,
                          text:
                              'Beim Scan gehen die ausgewählten Bilder mit deinem API-Key an OpenRouter. Die manuelle Erfassung funktioniert offline.',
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
                          onChanged: !inputsEnabled || _savingImagePreference
                              ? null
                              : _setSaveScanImages,
                          secondary: Icon(
                            Icons.photo_camera_outlined,
                            color: scheme.secondary,
                          ),
                          title: const Text('Fotos am Eintrag behalten'),
                          subtitle: const Text(
                            'Das erste Scan-Foto bleibt am Eintrag gespeichert.',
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
                      title: 'Über DieselDusel',
                      subtitle: AppUpdater.enabled
                          ? 'Version und Aktualisierungen'
                          : 'Getrennte Vorschau',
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
                        if (!AppUpdater.enabled)
                          const StatusBanner(
                            title: 'Vorschau',
                            message:
                                'Diese App verwendet ihr eigenes Fahrtenbuch. Änderungen haben keinen Einfluss auf die installierte Hauptversion.',
                          )
                        else ...[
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
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    SettingsSection(
                      title: 'Gefahrenzone',
                      subtitle:
                          'Diese Aktion lässt sich nicht rückgängig machen',
                      children: [
                        _dataTile(
                          _DataAction.clear,
                          icon: Icons.delete_forever_rounded,
                          title: 'Alle Fahrten löschen',
                          subtitle: 'Entfernt alle Einträge und Scan-Fotos',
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
