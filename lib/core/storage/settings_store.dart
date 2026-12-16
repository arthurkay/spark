import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsStore {
  static const _themeModeKey = 'opencode_theme_mode';
  static const _collapseToolWidgetsKey = 'opencode_collapse_tool_widgets';
  static const _legacyCollapseFilePermissionsKey =
      'opencode_collapse_file_permissions';
  static const _lastRouteKey = 'opencode_last_route';
  static const _scrollPositionPrefix = 'opencode_scroll_';
  static const _ttsVoiceNameKey = 'opencode_tts_voice_name';
  static const _ttsVoiceLocaleKey = 'opencode_tts_voice_locale';
  static const _rabbitHoleKey = 'opencode_rabbit_hole';
  static const _legacyAutoApproveKey = 'opencode_auto_approve_permissions';
  static const _autoApproveSessionsKey = 'opencode_auto_approve_sessions';
  static const _autoSaveFilesKey = 'opencode_auto_save_files';

  Future<String> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themeModeKey) ?? 'system';
  }

  Future<void> saveThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode);
  }

  Future<bool> loadCollapseToolWidgets() async {
    final prefs = await SharedPreferences.getInstance();
    // Migrate from old key if present.
    if (!prefs.containsKey(_collapseToolWidgetsKey) &&
        prefs.containsKey(_legacyCollapseFilePermissionsKey)) {
      final old = prefs.getBool(_legacyCollapseFilePermissionsKey) ?? false;
      await prefs.setBool(_collapseToolWidgetsKey, old);
      await prefs.remove(_legacyCollapseFilePermissionsKey);
      return old;
    }
    return prefs.getBool(_collapseToolWidgetsKey) ?? true;
  }

  Future<void> saveCollapseToolWidgets(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_collapseToolWidgetsKey, value);
  }

  Future<String?> loadLastRoute() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastRouteKey);
  }

  Future<void> saveLastRoute(String route) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastRouteKey, route);
  }

  /// The narration voice, or null for the engine default.
  Future<({String name, String locale})?> loadTtsVoice() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_ttsVoiceNameKey);
    final locale = prefs.getString(_ttsVoiceLocaleKey);
    if (name == null || name.isEmpty || locale == null || locale.isEmpty) {
      return null;
    }
    return (name: name, locale: locale);
  }

  Future<void> saveTtsVoice(String name, String locale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ttsVoiceNameKey, name);
    await prefs.setString(_ttsVoiceLocaleKey, locale);
  }

  Future<void> clearTtsVoice() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_ttsVoiceNameKey);
    await prefs.remove(_ttsVoiceLocaleKey);
  }

  Future<double?> loadScrollPosition(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('$_scrollPositionPrefix$key');
  }

  Future<void> saveScrollPosition(String key, double offset) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('$_scrollPositionPrefix$key', offset);
  }

  Future<bool> loadRabbitHole() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_rabbitHoleKey) ?? false;
  }

  Future<void> saveRabbitHole(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_rabbitHoleKey, value);
  }

  /// Sessions whose permission requests are approved automatically. The old
  /// server-wide switch is dropped rather than migrated: carrying it over would
  /// keep approving every session without the user choosing which.
  Future<Set<String>> loadAutoApproveSessions() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_legacyAutoApproveKey);
    return (prefs.getStringList(_autoApproveSessionsKey) ?? const []).toSet();
  }

  Future<void> saveAutoApproveSessions(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_autoApproveSessionsKey, ids.toList());
  }

  Future<bool> loadAutoSaveFiles() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoSaveFilesKey) ?? true;
  }

  Future<void> saveAutoSaveFiles(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoSaveFilesKey, value);
  }
}

extension WindowBoundsStore on SettingsStore {
  static const _windowBoundsKey = 'opencode_window_bounds';

  Future<Rect?> loadWindowBounds() async {
    final prefs = await SharedPreferences.getInstance();
    final parts = prefs.getStringList(_windowBoundsKey);
    if (parts == null || parts.length != 4) return null;
    final values = parts.map(double.tryParse).toList();
    if (values.any((v) => v == null)) return null;
    return Rect.fromLTWH(values[0]!, values[1]!, values[2]!, values[3]!);
  }

  Future<void> saveWindowBounds(Rect bounds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_windowBoundsKey, [
      bounds.left.toString(),
      bounds.top.toString(),
      bounds.width.toString(),
      bounds.height.toString(),
    ]);
  }
}

final settingsStoreProvider = Provider<SettingsStore>((ref) {
  return SettingsStore();
});
