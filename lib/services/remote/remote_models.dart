/// Lifecycle of the optional remote backup as shown in the interface.
enum RemotePhase {
  /// Stored settings have not been read yet.
  loading,

  /// No target is connected on this device.
  off,

  /// Everything known to this device is safely stored remotely.
  idle,

  /// Local changes are waiting for the next backup.
  pending,
  running,

  /// The last attempt failed; changes stay marked and are retried.
  failed,
}

class RemoteBackupState {
  const RemoteBackupState({
    required this.phase,
    this.host,
    this.user,
    this.auto = true,
    this.insecureLocal = false,
    this.lastSuccess,
    this.error,
    this.progress,
    this.isGoogle = false,
    this.hasPassphrase = true,
    this.needsSignIn = false,
  });

  final RemotePhase phase;

  /// Host name only. The complete address never leaves the service.
  final String? host;
  final String? user;
  final bool auto;

  /// The connection uses plain http inside a private network.
  final bool insecureLocal;

  /// Local time of the last run that confirmed a complete remote copy.
  final DateTime? lastSuccess;
  final String? error;

  /// 0..1 while [RemotePhase.running], otherwise null.
  final double? progress;

  /// Kept in the user's Google Drive instead of on a server.
  final bool isGoogle;

  /// Only the user's own password opens the backup. Otherwise the key lies
  /// next to it in Google Drive.
  final bool hasPassphrase;

  /// Google wants the user to sign in again before anything can happen.
  final bool needsSignIn;

  bool get isConfigured =>
      phase != RemotePhase.loading && phase != RemotePhase.off;
}

/// Connection data entered by the user. Deliberately has no toString().
class RemoteTarget {
  const RemoteTarget({
    required this.url,
    required this.user,
    required this.password,
  });

  /// The Google Drive of [user]. The permission itself is kept by Google.
  const RemoteTarget.google(this.user) : url = googleUrl, password = '';

  static const googleUrl = 'google-drive';

  bool get isGoogle => url == googleUrl;

  final String url;
  final String user;
  final String password;
}

class RemoteSnapshot {
  const RemoteSnapshot({
    required this.name,
    required this.createdAt,
    this.sizeBytes,
  });

  final String name;

  /// Taken from the file name, always UTC.
  final DateTime createdAt;

  /// Size of the encrypted manifest, without photos.
  final int? sizeBytes;
}

/// Result of a connection check.
class RemoteProbe {
  const RemoteProbe({
    required this.hasVault,
    required this.insecureLocal,
    required this.snapshotCount,
    this.needsPassphrase = true,
  });

  /// Whether the user has to enter the password of an existing vault.
  final bool needsPassphrase;
  final bool hasVault;
  final bool insecureLocal;
  final int snapshotCount;
}

/// Carries a complete German message for the user. Messages never contain
/// credentials, keys or full addresses.
class RemoteBackupException implements Exception {
  const RemoteBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The connection was closed on purpose, for example by disconnecting.
class RemoteBackupCancelled extends RemoteBackupException {
  const RemoteBackupCancelled() : super('Der Vorgang wurde abgebrochen.');
}

/// Only the user can continue, by signing in to Google.
class RemoteSignInRequired extends RemoteBackupException {
  const RemoteSignInRequired([
    super.message =
        'Melde dich noch einmal bei Google an, um weiter zu sichern.',
  ]);
}
