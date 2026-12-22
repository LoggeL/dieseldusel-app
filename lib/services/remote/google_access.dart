import '../../platform/platform.dart' as platform;

/// Permission to use the app's own files in the user's Google Drive. Abstract
/// so tests do not need Google.
abstract interface class GoogleAccess {
  /// False where Google sign-in is impossible or not set up.
  bool get isAvailable;

  /// Loads what a later sign-in needs. Browsers only allow the sign-in window
  /// right after a tap, so there is no time for this then.
  void prepare();

  /// A valid access token. Without [interactive] it never shows anything and
  /// throws [RemoteSignInRequired] if the user has to act. [choose] offers
  /// all accounts instead of continuing with [account].
  Future<String> token({
    String? account,
    bool interactive = false,
    bool choose = false,
  });

  /// Google refused [token]; the next one must be new.
  Future<void> forget(String token);
}

class DeviceGoogleAccess implements GoogleAccess {
  DeviceGoogleAccess();

  String? _token;
  String? _account;
  DateTime _until = DateTime(0);

  @override
  bool get isAvailable => platform.googleAvailable;

  @override
  void prepare() => platform.prepareGoogle().ignore();

  @override
  Future<String> token({
    String? account,
    bool interactive = false,
    bool choose = false,
  }) async {
    final known = _token;
    if (!choose &&
        known != null &&
        (_account == null || _account == account) &&
        DateTime.now().isBefore(_until)) {
      _account = account;
      return known;
    }
    _token = null;
    final fresh = await platform.requestGoogleToken(
      account: choose ? null : account,
      interactive: interactive || choose,
      choose: choose,
    );
    _account = choose ? null : account;
    _until = DateTime.now().add(fresh.lifetime);
    return _token = fresh.token;
  }

  @override
  Future<void> forget(String token) async {
    if (_token == token) _token = null;
    await platform.discardGoogleToken(token);
  }
}
