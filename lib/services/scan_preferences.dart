import 'package:shared_preferences/shared_preferences.dart';

import 'ai_scanner.dart';

/// Retain the installed app's keys. An unset default and a deliberate opt-out
/// have different meanings. Saving the profile must not change photo storage.
class ScanPreferences {
  const ScanPreferences._(this._values);

  final SharedPreferences _values;
  static const _save = 'save_scan_images';
  static const _name = 'user_name';
  static const _key = 'openrouter_api_key';
  static const _model = 'openrouter_model';

  /// Older versions stored their default as if the user had chosen it.
  static const _formerDefault = 'google/gemini-3-flash-preview';

  static Future<ScanPreferences> load() async =>
      ScanPreferences._(await SharedPreferences.getInstance());

  bool get keepPhotos => _values.getBool(_save) ?? true;
  String get userName => _values.getString(_name) ?? '';
  String get apiKey => _values.getString(_key)?.trim() ?? '';
  String get model {
    final value = _values.getString(_model)?.trim() ?? '';
    return value.isEmpty || value == _formerDefault
        ? AiScanner.defaultModel
        : value;
  }

  AiScanner? get scanner =>
      apiKey.isEmpty ? null : AiScanner(apiKey: apiKey, model: model);

  Future<void> setKeepPhotos(bool value) async {
    if (!await _values.setBool(_save, value)) {
      throw StateError('Speichern fehlgeschlagen.');
    }
  }

  Future<void> saveProfile({
    required String key,
    required String model,
    required String name,
  }) async {
    final saved = await Future.wait([
      _values.setString(_key, key.trim()),
      // Empty stands for the default, so a later one takes effect.
      _values.setString(
        _model,
        model.trim() == AiScanner.defaultModel ? '' : model.trim(),
      ),
      _values.setString(_name, name.trim()),
    ]);
    if (saved.contains(false)) throw StateError('Speichern fehlgeschlagen.');
  }
}
