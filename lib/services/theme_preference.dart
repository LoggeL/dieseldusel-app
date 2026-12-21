import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide brightness choice. Follows the device until the user decides.
class ThemePreference extends ValueNotifier<ThemeMode> {
  ThemePreference() : super(ThemeMode.system);

  static const _key = 'theme_mode';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    value = ThemeMode.values.asNameMap()[prefs.getString(_key)] ?? value;
  }

  Future<void> choose(ThemeMode mode) async {
    value = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, mode.name);
  }
}

class ThemeScope extends InheritedNotifier<ThemePreference> {
  const ThemeScope({
    super.key,
    required ThemePreference super.notifier,
    required super.child,
  });

  static ThemePreference? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeScope>()?.notifier;
}
