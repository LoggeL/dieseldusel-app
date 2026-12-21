import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../services/scan_preferences.dart';
import '../widgets/app_ui.dart';

class ScanSettings extends StatefulWidget {
  const ScanSettings({super.key});

  @override
  State<ScanSettings> createState() => _ScanSettingsState();
}

class _ScanSettingsState extends State<ScanSettings> {
  final _form = GlobalKey<FormState>();
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _name = TextEditingController();
  bool _hidden = true;
  bool _busy = false;
  ScanPreferences? _prefs;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await ScanPreferences.load();
      if (!mounted) return;
      _key.text = prefs.apiKey;
      _model.text = prefs.model;
      _name.text = prefs.userName;
      setState(() => _prefs = prefs);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Gespeicherte Einstellungen sind nicht verfügbar.',
        );
      }
    }
  }

  Future<void> _save() async {
    final prefs = _prefs;
    if (prefs == null || _busy || !_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      await prefs.saveProfile(
        key: _key.text,
        model: _model.text,
        name: _name.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error =
            'Die Einstellungen konnten nicht vollständig gespeichert werden.';
        _busy = false;
      });
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _prefs != null && !_busy;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan & Profil')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Form(
              key: _form,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(AppSpacing.page),
                children: [
                  const StatusBanner(
                    title: 'Automatische Erkennung',
                    message:
                        'Beim Auslesen sendest du die gewählten Bilder an OpenRouter. Du kannst Fotos auch offline anhängen und die Werte selbst eintragen.',
                    icon: Icons.document_scanner_outlined,
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _key,
                    enabled: enabled,
                    obscureText: _hidden,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'OpenRouter API-Key',
                      suffixIcon: IconButton(
                        tooltip: _hidden
                            ? 'API-Key anzeigen'
                            : 'API-Key ausblenden',
                        onPressed: () => setState(() => _hidden = !_hidden),
                        icon: Icon(
                          _hidden
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                    validator: _validateToken,
                  ),
                  const SizedBox(height: 18),
                  TextFormField(
                    controller: _model,
                    enabled: enabled,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Modell-ID',
                      helperText: 'Leer lassen für das Standardmodell',
                    ),
                    validator: _validateToken,
                  ),
                  const SizedBox(height: 28),
                  TextFormField(
                    controller: _name,
                    enabled: enabled,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Dein Name (optional)',
                      helperText: 'Als Betreff beim Teilen der JSON-Datei',
                      helperMaxLines: 3,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  FilledButton.icon(
                    onPressed: enabled ? _save : null,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Speichern'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _validateToken(String? value) =>
      (value ?? '').trim().contains(RegExp(r'\s'))
      ? 'Bitte Leerzeichen entfernen.'
      : null;
}
