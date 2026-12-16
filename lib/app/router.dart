import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api/providers.dart';
import '../core/storage/settings_store.dart';
import '../features/chat/chat_screen.dart';
import '../features/chat/voice_mode_screen.dart';
import '../features/connection/connection_screen.dart';
import '../features/connection/settings_screen.dart';
import '../features/connection/welcome_screen.dart';
import '../features/files/diff_screen.dart';
import '../features/files/files_screen.dart';
import '../features/files/pdf_reader_screen.dart';
import '../features/sessions/directory_browser.dart';
import '../features/sessions/sessions_screen.dart';
import '../features/local_server/opencode_locator.dart';
import '../features/terminal/terminal_screen.dart';
import '../features/workspace/workspace_screen.dart';
import 'desktop_shell.dart';
import 'motion.dart';
import '../features/agents/agents_screen.dart';
import '../features/agents/run_screen.dart';

/// A page pushed onto the navigation stack.
///
Page<void> _stackPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: Motion.slow,
    reverseTransitionDuration: Motion.slowExit,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final incoming = CurvedAnimation(
        parent: animation,
        curve: Motion.settle,
        reverseCurve: Motion.lift,
      );
      final covered = CurvedAnimation(
        parent: secondaryAnimation,
        curve: Motion.settle,
        reverseCurve: Motion.lift,
      );
      if (Motion.reduced(context)) {
        return FadeTransition(opacity: incoming, child: child);
      }
      return SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-0.08, 0),
        ).animate(covered),
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0.6).animate(covered),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(incoming),
            child: FadeTransition(opacity: incoming, child: child),
          ),
        ),
      );
    },
  );
}

/// The root page. Not part of the push stack — it cross-fades, since there is
/// no spatial relationship between "welcome" and "projects".
Page<void> _rootPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: Motion.slow,
    reverseTransitionDuration: Motion.slowExit,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final fade = FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Motion.settle),
        child: child,
      );
      if (Motion.reduced(context)) return fade;
      final covered = CurvedAnimation(
        parent: secondaryAnimation,
        curve: Motion.settle,
        reverseCurve: Motion.lift,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-0.08, 0),
        ).animate(covered),
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0.6).animate(covered),
          child: fade,
        ),
      );
    },
  );
}

GoRouter createRouter(Ref ref) {
  return GoRouter(
    initialLocation: '/',
    refreshListenable: _ConnectionListenable(ref),
    redirect: (context, state) {
      // '/' is recorded like any other location. Skipping it meant backing out
      // to the project list left the previous deep route stored, so the next
      // launch reopened that screen instead of the list you actually left the
      // app on. `main()` treats a saved '/' as "no restore needed", which is
      // already correct since '/' is the initial location.
      ref.read(settingsStoreProvider).saveLastRoute(state.uri.toString());
      return null;
    },
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            DesktopShell(path: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) =>
                _rootPage(state, const _HomeRouter()),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) =>
                _stackPage(state, const SettingsScreen()),
          ),
          GoRoute(
            path: '/servers/add',
            pageBuilder: (context, state) =>
                _stackPage(state, const ConnectionScreen()),
          ),
          GoRoute(
            path: '/servers/:id/edit',
            pageBuilder: (context, state) => _stackPage(
              state,
              ConnectionScreen(serverId: state.pathParameters['id']),
            ),
          ),
          GoRoute(
            path: '/session/:id',
            pageBuilder: (context, state) => _stackPage(
              state,
              ChatScreen(sessionId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/session/:id/files',
            pageBuilder: (context, state) => _stackPage(
              state,
              FilesScreen(sessionId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/session/:id/pdf',
            pageBuilder: (context, state) {
              final query = state.uri.queryParameters;
              return _stackPage(
                state,
                PdfReaderScreen(
                  sessionId: state.pathParameters['id']!,
                  path: query['path'] ?? '',
                  directory: query['directory'],
                ),
              );
            },
          ),
          GoRoute(
            path: '/workspace/:worktree/browse',
            pageBuilder: (context, state) => _stackPage(
              state,
              DirectoryBrowserScreen(
                directory: Uri.decodeComponent(
                  state.pathParameters['worktree']!,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/new-session',
            pageBuilder: (context, state) =>
                _stackPage(state, const DirectoryBrowserScreen()),
          ),
          GoRoute(
            path: '/session/:id/run',
            pageBuilder: (context, state) => _stackPage(
              state,
              RunScreen(sessionId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/workspace/:worktree/agents',
            pageBuilder: (context, state) => _stackPage(
              state,
              AgentsScreen(
                directory: Uri.decodeComponent(
                  state.pathParameters['worktree']!,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/session/:id/diff',
            pageBuilder: (context, state) => _stackPage(
              state,
              DiffScreen(sessionId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/session/:id/terminal',
            pageBuilder: (context, state) => _stackPage(
              state,
              TerminalScreen(sessionId: state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/session/:id/workspace',
            redirect: (context, state) => isDesktopPlatform
                ? null
                : '/session/${state.pathParameters['id']}',
            pageBuilder: (context, state) => _stackPage(
              state,
              WorkspaceScreen(sessionId: state.pathParameters['id']!),
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/session/:id/voice',
        pageBuilder: (context, state) => _stackPage(
          state,
          VoiceModeScreen(sessionId: state.pathParameters['id']!),
        ),
      ),
    ],
  );
}

class _ConnectionListenable extends ChangeNotifier {
  _ConnectionListenable(Ref ref) {
    ref.listen(serverManagerProvider, (prev, next) => notifyListeners());
  }
}

class _HomeRouter extends ConsumerWidget {
  const _HomeRouter();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configs = ref.watch(serverManagerProvider).configs;
    if (configs.isEmpty) return const WelcomeScreen();
    return const ProjectsScreen();
  }
}
