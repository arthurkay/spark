import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spark/core/models/project.dart';
import 'package:spark/core/models/session.dart';
import 'package:spark/features/sessions/project_actions.dart';

void main() {
  const a = Project(id: 'pa', worktree: '/work/a');
  const b = Project(id: 'pb', worktree: '/work/b');

  Session session(String id, {String? projectID, String? directory}) =>
      Session(id: id, projectID: projectID, directory: directory);

  test('a removed project stays hidden while only deleted sessions remain', () {
    final removed = {
      'pa': {'s1', 's2'},
    };
    expect(visibleProjects([a, b], removed, const []), [b]);
    expect(visibleProjects([a, b], removed, [session('s1', projectID: 'pa')]), [
      b,
    ]);
  });

  test('a new session brings a removed project back', () {
    final removed = {
      'pa': {'s1'},
    };
    expect(visibleProjects([a, b], removed, [session('s9', projectID: 'pa')]), [
      a,
      b,
    ]);
  });

  test('sessions without a project id match by directory', () {
    expect(sessionInProject(session('s', directory: '/work/a'), a), isTrue);
    expect(sessionInProject(session('s', directory: '/work/b'), a), isFalse);
    expect(
      sessionInProject(session('s', projectID: 'pb', directory: '/work/a'), a),
      isFalse,
    );
  });

  test('project names are validated and joined to the parent', () {
    expect(validateProjectName('  '), isNotNull);
    expect(validateProjectName('a/b'), isNotNull);
    expect(validateProjectName('..'), isNotNull);
    expect(validateProjectName(' demo '), isNull);
    expect(projectDirectory('/home/me', ' demo '), '/home/me/demo');
    expect(projectDirectory('/', 'demo'), '/demo');
  });

  test('removed projects persist', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(removedProjectsProvider);
    await c.read(removedProjectsProvider.notifier).markRemoved('pa', {'s1'});
    expect(c.read(removedProjectsProvider), {
      'pa': {'s1'},
    });
  });
}
