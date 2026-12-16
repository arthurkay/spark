import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'settings_store.dart';

ThemeMode themeModeFromString(String value) {
  switch (value) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    case 'system':
    default:
      return ThemeMode.system;
  }
}

String themeModeToString(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.light:
      return 'light';
    case ThemeMode.dark:
      return 'dark';
    case ThemeMode.system:
      return 'system';
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, String>((
  ref,
) {
  return ThemeModeNotifier(ref);
});

class ThemeModeNotifier extends StateNotifier<String> {
  ThemeModeNotifier(this.ref) : super('system') {
    _init();
  }

  final Ref ref;

  Future<void> _init() async {
    final stored = await ref.read(settingsStoreProvider).loadThemeMode();
    if (mounted) state = stored;
  }

  Future<void> setMode(String mode) async {
    state = mode;
    await ref.read(settingsStoreProvider).saveThemeMode(mode);
  }
}

final collapseToolWidgetsProvider =
    StateNotifierProvider<CollapseToolWidgetsNotifier, bool>((ref) {
      return CollapseToolWidgetsNotifier(ref);
    });

class CollapseToolWidgetsNotifier extends StateNotifier<bool> {
  CollapseToolWidgetsNotifier(this.ref) : super(true) {
    _init();
  }

  final Ref ref;

  Future<void> _init() async {
    final stored = await ref
        .read(settingsStoreProvider)
        .loadCollapseToolWidgets();
    if (mounted) state = stored;
  }

  Future<void> toggle() async {
    state = !state;
    await ref.read(settingsStoreProvider).saveCollapseToolWidgets(state);
  }
}

/// Sessions whose permission requests are approved without asking. Scoped
/// per session on purpose: one switch for the whole server would approve
/// requests from sessions running elsewhere, such as a desktop terminal.
final autoApproveSessionsProvider =
    StateNotifierProvider<AutoApproveSessionsNotifier, Set<String>>((ref) {
      return AutoApproveSessionsNotifier(ref);
    });

class AutoApproveSessionsNotifier extends StateNotifier<Set<String>> {
  AutoApproveSessionsNotifier(this.ref) : super(const {}) {
    _init();
  }

  final Ref ref;

  Future<void> _init() async {
    final stored = await ref
        .read(settingsStoreProvider)
        .loadAutoApproveSessions();
    if (mounted) state = {...state, ...stored};
  }

  Future<void> set(String sessionId, bool enabled) async {
    state = enabled ? {...state, sessionId} : ({...state}..remove(sessionId));
    await ref.read(settingsStoreProvider).saveAutoApproveSessions(state);
  }

  Future<void> clear() async {
    state = const {};
    await ref.read(settingsStoreProvider).saveAutoApproveSessions(state);
  }
}

final autoSaveFilesProvider =
    StateNotifierProvider<AutoSaveFilesNotifier, bool>((ref) {
      return AutoSaveFilesNotifier(ref);
    });

class AutoSaveFilesNotifier extends StateNotifier<bool> {
  AutoSaveFilesNotifier(this.ref) : super(true) {
    _init();
  }

  final Ref ref;

  Future<void> _init() async {
    final stored = await ref.read(settingsStoreProvider).loadAutoSaveFiles();
    if (mounted) state = stored;
  }

  Future<void> toggle() async {
    state = !state;
    await ref.read(settingsStoreProvider).saveAutoSaveFiles(state);
  }

  Future<void> setValue(bool value) async {
    state = value;
    await ref.read(settingsStoreProvider).saveAutoSaveFiles(state);
  }
}
