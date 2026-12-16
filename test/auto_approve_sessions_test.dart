import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spark/core/storage/settings_provider.dart';

void main() {
  test('auto-allow is per session and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(autoApproveSessionsProvider);
    await Future<void>.delayed(Duration.zero);
    await c.read(autoApproveSessionsProvider.notifier).set('ses_a', true);
    expect(c.read(autoApproveSessionsProvider), {'ses_a'});

    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    reloaded.read(autoApproveSessionsProvider);
    await Future<void>.delayed(Duration.zero);
    expect(reloaded.read(autoApproveSessionsProvider), {'ses_a'});

    await reloaded
        .read(autoApproveSessionsProvider.notifier)
        .set('ses_a', false);
    expect(reloaded.read(autoApproveSessionsProvider), isEmpty);
  });

  test('the old server-wide switch is not carried over', () async {
    SharedPreferences.setMockInitialValues({
      'opencode_auto_approve_permissions': true,
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(autoApproveSessionsProvider);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(autoApproveSessionsProvider), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('opencode_auto_approve_permissions'), isFalse);
  });
}
