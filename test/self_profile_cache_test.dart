import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bni_app/local_connect/self_profile.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/local_connect/local_bluetooth.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_sync.dart';

import 'support/members_fixtures.dart';
import 'local_connect_test.dart' as fixture;

const own = SelfProfile(
  '1001',
  'synthetic-kim',
  LocalCard(
    name: 'Kim Muster',
    chapter: 'Beispielchapter',
    company: 'Musterunternehmen',
  ),
  chapterId: '44628',
);

class OwnApi implements SelfProfileApi {
  int reads = 0;
  SelfProfile value = own;
  ProfileFailure? failure;
  Completer<SelfProfile>? pending;
  @override
  Future<SelfProfile> read(AppBaseSession session) async {
    reads++;
    if (failure case final problem?) throw ProfileException(problem);
    return pending == null ? value : pending!.future;
  }
}

class ControlledProfiles extends FixtureProfiles {
  Map<String, dynamic>? reply;
  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) async =>
      MemberSyncResponse.fromJson(reply ?? syncJson(cursor: cursor));
}

class DelayedStore extends MemoryMemberStore {
  Completer<void>? gate;
  @override
  Future<void> write(String value, List<String> photoKeys) async {
    final block = gate;
    if (block != null) {
      gate = null;
      await block.future;
    }
    await super.write(value, photoKeys);
  }
}

Future<MembersController> signedIn(
  MemberStore store, {
  FixtureProfiles? api,
}) async {
  final members = MembersController(api ?? FixtureProfiles(), store: store);
  await members.login('synthetic', 'test-input', loadMembers: false);
  return members;
}

void main() {
  test('Reopening local preview reads its account-bound cache without another request', () async {
    final store = MemoryMemberStore(), api = OwnApi();
    final members = await signedIn(store);
    var local = LocalConnectController(
      fixture.FixtureBluetooth(),
      api,
      members,
    );
    await local.loadProfile();
    expect(api.reads, 1);
    expect(members.selfProfile?.memberId, own.memberId);
    local.dispose();
    local = LocalConnectController(fixture.FixtureBluetooth(), api, members);
    await local.loadProfile();
    expect(api.reads, 1);
    expect(local.profile?.card.name, own.card.name);
    final state = jsonDecode(store.value!);
    expect(state['self_profile']['account_id'], '1001');
    local.dispose();
    members.dispose();
  });
  test('A fresh controller restores its own card offline from the same vault state', () async {
    final store = MemoryMemberStore();
    var members = await signedIn(store);
    await members.rememberSelfProfile(
      members.session!,
      own,
      members.selfProfileRevision,
    );
    members.dispose();
    final remote = FixtureProfiles()..readFailure = ProfileFailure.network;
    members = MembersController(remote, store: store);
    await members.restore();
    final api = OwnApi()..failure = ProfileFailure.network;
    final local = LocalConnectController(
      fixture.FixtureBluetooth(),
      api,
      members,
    );
    await local.loadProfile();
    expect(api.reads, 0);
    expect(local.profile?.card.name, 'Kim Muster');
    local.dispose();
    members.dispose();
  });
  test('Logout deletes the persisted own profile and late results cannot restore it', () async {
    final store = MemoryMemberStore();
    final members = await signedIn(store);
    final api = OwnApi()..pending = Completer<SelfProfile>();
    final local = LocalConnectController(
      fixture.FixtureBluetooth(),
      api,
      members,
    );
    final loading = local.loadProfile();
    await members.logout();
    api.pending!.complete(own);
    await loading;
    expect(members.selfProfile, isNull);
    expect(local.profile, isNull);
    expect(store.value, isNull);
    local.dispose();
    members.dispose();
  });
  test(
    'Confirmed permission revocation clears the own card and its stored copy',
    () async {
      final store = MemoryMemberStore();
      final members = await signedIn(store);
      final api = OwnApi();
      final local = LocalConnectController(
        fixture.FixtureBluetooth(),
        api,
        members,
      );
      await local.loadProfile();
      api.failure = ProfileFailure.forbidden;
      await local.loadProfile(refresh: true);
      expect(local.profile, isNull);
      await Future<void>.delayed(Duration.zero);
      expect(api.reads, 2);
      expect(members.selfProfile, isNull);
      expect(jsonDecode(store.value!)['self_profile'], isNull);
      local.dispose();
      members.dispose();
    },
  );
  test('A stored card owned by another account fails closed', () async {
    final store = MemoryMemberStore();
    var members = await signedIn(store);
    await members.rememberSelfProfile(
      members.session!,
      own,
      members.selfProfileRevision,
    );
    members.dispose();
    final state = jsonDecode(store.value!);
    state['self_profile']['account_id'] = '1002';
    store.value = jsonEncode(state);
    members = MembersController(FixtureProfiles(), store: store);
    await members.restore();
    expect(members.selfProfile, isNull);
    expect(members.authenticated, isFalse);
    expect(store.value, isNull);
    members.dispose();
  });
  test('Wrong-account network cards are never committed', () async {
    final store = MemoryMemberStore();
    final members = await signedIn(store);
    final api = OwnApi()
      ..value = const SelfProfile(
        '1002',
        'other',
        LocalCard(name: 'Other', chapter: 'Other'),
      );
    final local = LocalConnectController(
      fixture.FixtureBluetooth(),
      api,
      members,
    );
    await local.loadProfile();
    expect(local.profile, isNull);
    expect(local.profileError, ProfileFailure.invalidResponse);
    expect(members.selfProfile, isNull);
    local.dispose();
    members.dispose();
  });
  test('Unchanged member synchronization preserves the own card; changed fields invalidate it', () async {
    final store = MemoryMemberStore(), remote = ControlledProfiles();
    final members = await signedIn(store, api: remote);
    await members.refresh();
    await members.rememberSelfProfile(
      members.session!,
      own,
      members.selfProfileRevision,
    );
    await members.refresh();
    expect(members.selfProfile, isNotNull);
    final changed = syncJson()
      ..['mode'] = 'delta'
      ..['from_cursor'] = members.snapshot!.cursor
      ..['next_cursor'] = nextTestCursor;
    (changed['upserts'] as List)[0]['company'] = null;
    remote.reply = changed;
    await members.refresh();
    expect(members.selfProfile, isNull);
    expect(jsonDecode(store.value!)['self_profile'], isNull);
    members.dispose();
  });
  test('A member deletion invalidates cached self data', () async {
    final store = MemoryMemberStore(), remote = ControlledProfiles();
    final members = await signedIn(store, api: remote);
    await members.refresh();
    await members.rememberSelfProfile(
      members.session!,
      own,
      members.selfProfileRevision,
    );
    final changed = syncJson(cursor: members.snapshot!.cursor)
      ..['upserts'] = []
      ..['deleted_ids'] = ['synthetic-kim']
      ..['count'] = 1;
    remote.reply = changed;
    await members.refresh();
    expect(members.selfProfile, isNull);
    members.dispose();
  });
  test(
    'Concurrent own-card save preserves the newly committed chapter snapshot',
    () async {
      final store = DelayedStore();
      final members = await signedIn(store);
      final gate = Completer<void>();
      store.gate = gate;
      final syncing = members.refresh();
      await Future<void>.delayed(Duration.zero);
      final revision = members.selfProfileRevision;
      final caching = members.rememberSelfProfile(
        members.session!,
        own,
        revision,
      );
      gate.complete();
      await syncing;
      await caching;
      final state = jsonDecode(store.value!);
      expect(state['snapshot']['count'], 2);
      expect(state['self_profile']['member_id'], 'synthetic-kim');
      members.dispose();
    },
  );
  test('An invalidation while an own-profile request is pending prevents a stale commit', () async {
    final store = MemoryMemberStore();
    final members = await signedIn(store);
    final oldRevision = members.selfProfileRevision;
    await members.discardSelfProfile();
    expect(
      await members.rememberSelfProfile(members.session!, own, oldRevision),
      isFalse,
    );
    expect(members.selfProfile, isNull);
    members.dispose();
  });
}
