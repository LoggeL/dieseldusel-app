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
  });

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
