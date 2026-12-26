import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/members_fixtures.dart';

class _SessionChecks extends FixtureProfiles {
  int validations = 0;
  bool revoked = false;
  @override
  Future<AppBaseSession> currentSession(String token) async {
    validations++;
    if (revoked) throw const ProfileException(ProfileFailure.expired);
    return super.currentSession(token);
  }
}

void main() {
  test('Automatic roster retrieval waits a complete hour; manual refresh remains immediate', () async {
    final api = _SessionChecks();
    final owner = MembersController(api);
    addTearDown(owner.dispose);
    await owner.login('synthetic', 'synthetic');
    final synced = owner.lastSyncAt!;
    expect(api.reads, 1);
    for (final age in [
      Duration.zero,
      const Duration(minutes: 15),
      const Duration(minutes: 59, seconds: 59),
    ]) {
      await owner.refreshIfDue(now: synced.add(age));
      expect(api.reads, 1);
    }
    await owner.refreshIfDue(now: synced.add(const Duration(hours: 1)));
    expect(api.reads, 2);
    await owner.refresh();
    expect(api.reads, 3);
  });
  test('The one-hour gate survives a controller restart with its account-bound snapshot', () async {
    final store = MemoryMemberStore();
    final api = _SessionChecks();
    final old = MembersController(api, store: store);
    await old.login('synthetic', 'synthetic');
    final synced = old.lastSyncAt!;
    old.dispose();
    final owner = MembersController(api, store: store);
    addTearDown(owner.dispose);
    await owner.restore(loadMembers: false);
    await owner.refreshIfDue(now: synced.add(const Duration(minutes: 30)));
    expect(api.reads, 1);
    expect(api.validations, 1);
    await owner.refreshIfDue(now: synced.add(const Duration(hours: 1)));
    expect(api.reads, 2);
  });
  test('Missing roster loads immediately and session revocation is never delayed by the hour', () async {
    final api = _SessionChecks();
    final owner = MembersController(api);
    addTearDown(owner.dispose);
    await owner.login('synthetic', 'synthetic', loadMembers: false);
    expect(api.reads, 0);
    await owner.refreshIfDue();
    expect(api.reads, 1);
    api.revoked = true;
    await owner.validateSession();
    expect(owner.authenticated, isFalse);
    expect(owner.snapshot, isNull);
    await owner.refreshIfDue();
    expect(api.reads, 1);
  });
}
