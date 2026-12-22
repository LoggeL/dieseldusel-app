import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/platform.dart';
import '../services/remote/remote_backup.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';

/// Servers people actually own. Each preset only asks for what differs.
enum RemotePreset {
  nextcloud(
    'Nextcloud',
    'Adresse deiner Nextcloud',
    'cloud.beispiel.de',
    'Lege in Nextcloud unter Einstellungen, Sicherheit ein App-Passwort an.',
  ),
  hetzner(
    'Hetzner Storage Box',
    'Server der Storage Box',
    'u123456.your-storagebox.de',
    'Aktiviere in der Hetzner-Konsole WebDAV für die Storage Box.',
  ),
  synology(
    'Synology',
    'Adresse mit Port und Ordner',
    'nas.beispiel.de:5006/backup',
    'Dafür muss das Paket WebDAV Server auf der Synology laufen.',
  ),
  koofr(
    'Koofr',
    'Adresse',
    'app.koofr.net/dav/Koofr',
    'Erzeuge in Koofr unter Einstellungen, Passwort ein App-Passwort.',
  ),
  other(
    'Anderer WebDAV-Server',
    'WebDAV-Adresse',
    'dav.beispiel.de/ordner',
    'Jeder Server mit WebDAV und Schreibrechten funktioniert.',
  );

  const RemotePreset(this.label, this.addressLabel, this.example, this.hint);

  final String label;
  final String addressLabel;
  final String example;
  final String hint;

  /// Turns a pasted or typed address into the WebDAV folder.
  String url(String address, String user) {
    var value = address.trim();
    if (!value.contains('://')) value = 'https://$value';
    value = value.replaceFirst(RegExp(r'/+$'), '');
    if (this == nextcloud && !value.contains('/remote.php/')) {
      value = value.replaceFirst(RegExp(r'/index\.php.*$'), '');
      value = '$value/remote.php/dav/files/${Uri.encodeComponent(user.trim())}';
    }
    return value;
  }
}

enum _Step { target, secret }

class RemoteSetup extends StatefulWidget {
  const RemoteSetup({super.key, required this.remote});

  final RemoteBackupService remote;

  @override
  State<RemoteSetup> createState() => _RemoteSetupState();
}

class _RemoteSetupState extends State<RemoteSetup> {
  final _form = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _secret = TextEditingController();
  final _repeat = TextEditingController();

  /// The web version runs next to its own backup service. Browsers do not
  /// allow it to reach other servers.
  final _own = ownBackupService;

  late RemotePreset _preset = _own == null
      ? RemotePreset.nextcloud
      : RemotePreset.other;
  _Step _step = _Step.target;
  RemoteProbe? _probe;
  bool _busy = false;
  bool _visible = false;
  bool _understood = false;
  String? _error;

  /// Chosen by signing in. The form below describes a server otherwise.
  RemoteTarget? _google;
  bool _viaGoogle = false;

  /// Google Drive works without another password. This is the user's choice.
  bool _ownPassword = false;

  bool get _asksSecret =>
      _google == null || _probe!.needsPassphrase && _probe!.hasVault
      ? true
      : _ownPassword;

  @override
  void initState() {
    super.initState();
    if (widget.remote.offersGoogle) widget.remote.prepareGoogle();
  }

  @override
  void dispose() {
    for (final c in [_address, _user, _password, _secret, _repeat]) {
      c.dispose();
    }
    super.dispose();
  }

  RemoteTarget get _target => RemoteTarget(
    url: _own?.toString() ?? _preset.url(_address.text, _user.text),
    user: _user.text.trim(),
    password: _password.text,
  );

  Future<void> _run(
    Future<void> Function() action, {
    bool validate = true,
  }) async {
    if (_busy || validate && !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on RemoteBackupException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _error =
              'Das hat nicht geklappt. Prüfe deine Internetverbindung.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() => _run(() async {
    setState(() => _viaGoogle = false);
    final probe = await widget.remote.probe(_target);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _google = null;
      _probe = probe;
      _step = _Step.secret;
    });
  });

  Future<void> _useGoogle() => _run(validate: false, () async {
    setState(() => _viaGoogle = true);
    final target = await widget.remote.chooseGoogle();
    final probe = await widget.remote.probe(target);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    if (probe.hasVault && !probe.needsPassphrase) {
      return widget.remote.connect(target, passphrase: null);
    }
    setState(() {
      _google = target;
      _probe = probe;
      _step = _Step.secret;
    });
  });

  Future<void> _connect() => _run(() async {
    final fresh = !_probe!.hasVault;
    await widget.remote.connect(
      _google ?? _target,
      passphrase: _asksSecret ? _secret.text : null,
    );
    HapticFeedback.mediumImpact();
    if (fresh) {
      try {
        await widget.remote.backupNow();
      } on RemoteBackupException {
        // The status page shows why; the connection itself is in place.
      }
    }
  });

  void _back() => setState(() {
    _step = _Step.target;
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final first = _step == _Step.target;
    return PopScope(
      canPop: first && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _back();
      },
      child: Scaffold(
        appBar: AppBar(),
        body: Form(
          key: _form,
          child: PageTransitionSwitcher(
            reverse: first,
            duration: AppMotion.of(context, AppMotion.base),
            transitionBuilder: (child, animation, secondary) =>
                SharedAxisTransition(
                  animation: animation,
                  secondaryAnimation: secondary,
                  transitionType: SharedAxisTransitionType.horizontal,
                  fillColor: Colors.transparent,
                  child: child,
                ),
            child: Align(
              key: ValueKey(_step),
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.page,
                  ),
                  children: [
                    ...first ? _targetStep(context) : _secretStep(context),
                    if (!first || !_viaGoogle) ..._problem(),
                    const SizedBox(height: AppSpacing.xl),
                    FilledButton(
                      onPressed:
                          _busy ||
                              (!first &&
                                  !_probe!.hasVault &&
                                  _asksSecret &&
                                  !_understood)
                          ? null
                          : first
                          ? _check
                          : _connect,
                      child: _busy && !(first && _viaGoogle)
                          ? const SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                              ),
                            )
                          : Text(
                              first
                                  ? 'Verbindung prüfen'
                                  : _probe!.hasVault
                                  ? 'Backup öffnen'
                                  : _asksSecret
                                  ? 'Verschlüsselt sichern'
                                  : 'Backup starten',
                            ),
                    ),
                    const NavigationClearance(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _targetStep(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Text(
        _own == null
            ? 'Wohin soll dein Backup?'
            : widget.remote.offersGoogle
            ? 'Backup verbinden'
            : 'Mit deinem Server verbinden',
        style: theme.textTheme.headlineLarge,
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        _own == null
            ? 'Dein Fahrtenbuch wird nach jeder Änderung auf deinen eigenen Speicher kopiert.'
            : 'Hier holst du das Fahrtenbuch von deinem Handy in den Browser und sicherst jede Änderung.',
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      if (widget.remote.offersGoogle) ...[
        _GoogleCard(
          busy: _busy && _viaGoogle,
          onTap: _busy ? null : _useGoogle,
        ),
        if (_viaGoogle) ..._problem(),
        const SizedBox(height: AppSpacing.xl),
        Text('Oder auf deinem Server', style: theme.textTheme.titleLarge),
        const SizedBox(height: AppSpacing.sm),
      ],
      if (_own == null) ...[
        Wrap(
          spacing: AppSpacing.xs,
          children: [
            for (final preset in RemotePreset.values)
              ChoiceChip(
                label: Text(preset.label),
                showCheckmark: false,
                selected: preset == _preset,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _preset = preset;
                    _error = null;
                    if (preset == RemotePreset.koofr && _address.text.isEmpty) {
                      _address.text = preset.example;
                    }
                  });
                },
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        TextFormField(
          controller: _address,
          keyboardType: TextInputType.url,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: _preset.addressLabel,
            hintText: _preset.example,
          ),
          validator: _required,
        ),
        const SizedBox(height: AppSpacing.sm),
      ],
      TextFormField(
        controller: _user,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Benutzername'),
        validator: _required,
      ),
      const SizedBox(height: AppSpacing.sm),
      _secretField(
        _password,
        _preset == RemotePreset.nextcloud || _preset == RemotePreset.koofr
            ? 'App-Passwort'
            : 'Passwort',
        validator: _required,
        onDone: _check,
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        _own == null
            ? _preset.hint
            : 'Das Backup ist freiwillig. Benutzername und Passwort sind BACKUP_USER und BACKUP_PASSWORD aus Dokploy, ohne sie ist es auf dem Server ausgeschaltet. Für die Handy-App lautet die Adresse $_own',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }

  List<Widget> _secretStep(BuildContext context) {
    final theme = Theme.of(context);
    final probe = _probe!;
    final muted = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (_google case final google? when !probe.hasVault) {
      return [
        Text('Bereit für Google Drive', style: theme.textTheme.headlineLarge),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Angemeldet als ${google.user}. Dein Fahrtenbuch kommt in den Ordner „DieselDusel“ in deinem Google Drive. Andere Dateien sieht die App nicht.',
          style: muted,
        ),
        const SizedBox(height: AppSpacing.md),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Zusätzlich mit Passwort schützen'),
          subtitle: Text(
            _ownPassword
                ? 'Auch Google kann dein Fahrtenbuch dann nicht lesen.'
                : 'Ohne Passwort reicht deine Google-Anmeldung, um es zurückzuholen.',
          ),
          value: _ownPassword,
          onChanged: _busy
              ? null
              : (value) => setState(() => _ownPassword = value),
        ),
        if (_ownPassword) ...[
          const SizedBox(height: AppSpacing.sm),
          ..._newSecret(),
        ],
      ];
    }
    return [
      Text(
        probe.hasVault ? 'Backup gefunden' : 'Backup-Passwort festlegen',
        style: theme.textTheme.headlineLarge,
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        probe.hasVault
            ? '${_google == null ? 'Auf dem Server' : 'In deinem Google Drive'} ${probe.snapshotCount == 1 ? 'liegt ein gesicherter Stand' : 'liegen ${probe.snapshotCount} gesicherte Stände'}. Gib das Backup-Passwort ein, das du damals festgelegt hast.'
            : 'Damit verschlüsselt dieses Gerät alles vor dem Hochladen. Du brauchst es, um dein Fahrtenbuch auf einem anderen Gerät zu öffnen.',
        style: muted,
      ),
      if (probe.insecureLocal) ...[
        const SizedBox(height: AppSpacing.md),
        const StatusBanner(
          title: 'Verbindung ohne TLS',
          message:
              'Dein Fahrtenbuch bleibt verschlüsselt, aber das Server-Passwort ist im Heimnetz mitlesbar.',
          icon: Icons.lock_open_rounded,
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      if (probe.hasVault)
        _secretField(
          _secret,
          'Backup-Passwort',
          validator: _required,
          onDone: _connect,
        )
      else
        ..._newSecret(),
    ];
  }

  List<Widget> _problem() => [
    if (_error case final error?) ...[
      const SizedBox(height: AppSpacing.md),
      StatusBanner(
        title: 'Nicht verbunden',
        message: error,
        icon: Icons.error_outline_rounded,
        isError: true,
      ),
    ],
  ];

  List<Widget> _newSecret() => [
    _secretField(
      _secret,
      'Backup-Passwort',
      validator: (value) {
        if (value == null || value.isEmpty) return 'Bitte ausfüllen';
        return value.length < 10
            ? 'Mindestens 10 Zeichen, zum Beispiel vier Wörter'
            : null;
      },
    ),
    const SizedBox(height: AppSpacing.sm),
    _secretField(
      _repeat,
      'Backup-Passwort wiederholen',
      validator: (value) =>
          value == _secret.text ? null : 'Stimmt nicht überein',
    ),
    const SizedBox(height: AppSpacing.sm),
    CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: const Text(
        'Ich habe das Passwort notiert. Es lässt sich nicht zurücksetzen.',
      ),
      value: _understood,
      onChanged: (value) => setState(() => _understood = value ?? false),
    ),
  ];

  Widget _secretField(
    TextEditingController controller,
    String label, {
    required FormFieldValidator<String> validator,
    VoidCallback? onDone,
  }) => TextFormField(
    controller: controller,
    obscureText: !_visible,
    autocorrect: false,
    enableSuggestions: false,
    textInputAction: onDone == null
        ? TextInputAction.next
        : TextInputAction.done,
    onFieldSubmitted: onDone == null ? null : (_) => onDone(),
    decoration: InputDecoration(
      labelText: label,
      // "Weiter" on the keyboard leads to the next field, not to the eye.
      suffixIcon: ExcludeFocusTraversal(
        child: IconButton(
          tooltip: _visible ? 'Passwort verbergen' : 'Passwort anzeigen',
          icon: Icon(
            _visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
          onPressed: () => setState(() => _visible = !_visible),
        ),
      ),
    ),
    validator: validator,
  );

  static String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Bitte ausfüllen' : null;
}

class _GoogleCard extends StatelessWidget {
  const _GoogleCard({required this.onTap, required this.busy});

  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSecondaryContainer;
    return Material(
      color: theme.colorScheme.secondaryContainer,
      borderRadius: BorderRadius.circular(AppRadii.large),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Row(
            children: [
              Icon(Icons.add_to_drive_rounded, color: color, size: 32),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Google Drive',
                      style: theme.textTheme.titleLarge?.copyWith(color: color),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      busy ? 'Wird verbunden' : 'Mit Google anmelden, fertig',
                      style: theme.textTheme.bodyMedium?.copyWith(color: color),
                    ),
                  ],
                ),
              ),
              if (busy)
                SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: color,
                  ),
                )
              else
                Icon(Icons.chevron_right_rounded, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
