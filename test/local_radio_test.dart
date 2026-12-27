import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/nearby/nearby_api.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/nearby/nearby_widgets.dart';
import 'package:bni_app/settings/member_search.dart';

import 'support/member_search_fixtures.dart';

import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

void main() {
  late FakeNearbyClock clock;
  late MembersController account;
  late FixtureNearbyApi api;
  late NearbyController nearby;
  late DateTime wall;
  final peerId = List.filled(64, 'a').join();
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Map<Object?, Object?> peer({
    String channel = 'bluetooth',
    String id = '8000000000000001',
  }) => {
    'id': id,
    'peerId': peerId,
    'memberId': 'canonical-member',
    'chapterId': '67890',
    'name': 'Verified member',
    'chapterName': 'Test chapter',
    'channels': [channel],
    'status': {channel: 'authenticated'},
    'latitude': 50.95,
    'longitude': 7.12,
    'accuracy': 20,
    'observedAt': wall.toIso8601String(),
    'expiresNanos': clock.value! + 50000000000,
  };
  void fix() => nearby.updatePosition(
    DevicePosition(
      latitude: 50.95,
      longitude: 7.12,
      accuracy: 20,
      timestamp: wall,
    ),
  );
  setUp(() async {
    clock = FakeNearbyClock();
    wall = DateTime.utc(2026, 12, 21, 12);
    account = MembersController(FixtureProfiles());
    await account.login('synthetic', 'password', loadMembers: false);
    api = FixtureNearbyApi(clock: clock);
    nearby = NearbyController(
      api,
      account,
      startTimer: false,
      enabled: false,
      clock: () => wall,
      monotonicClock: clock,
    );
    nearby.configureAutomatic(false, accountId: account.session!.accountId);
    fix();
    await settle();
  });
  tearDown(() {
    nearby.dispose();
    account.dispose();
  });
  test('Additional transports preserve one identity and load profiles only on selection', () async {
    var loads = 0;
    nearby.localProfileLoader = (id) async {
      loads++;
      return const MemberProfile(
        id: 'canonical-member',
        name: 'Verified member',
      );
    };
    nearby.updateLocalPeers([
      peer(channel: 'lan'),
      peer(channel: 'aware', id: '8000000000000002'),
      peer(channel: 'mesh', id: '8000000000000003'),
      peer(channel: 'google', id: '8000000000000004'),
    ], enabled: true);
    expect(nearby.members, hasLength(1));
    expect(nearby.members.single.channels, {'lan', 'aware', 'mesh', 'google'});
    expect(api.publications, 0);
    expect(api.searches, 0);
    expect(loads, 0);
    await nearby.loadProfile(nearby.members.single);
    expect(loads, 1);
  });
  test(
    'LAN and Mesh unpositioned members obey channel consent and availability',
    () async {
      final service = MemorySearchService()
        ..accounts[account.session!.accountId] = const SearchChoices(
          lan: true,
          mesh: true,
        );
      final search = MemberSearchController(service, account, nearby);
      await settle();
      service.state = {
        'peers': [
          peer(channel: 'lan')..remove('latitude'),
          peer(channel: 'mesh', id: '8000000000000002')..remove('latitude'),
        ],
      };
      await search.resume();
      expect(nearbyLocalPeers(search), hasLength(1));
      expect(
        nearbyLocalPeers(search).single['channels'],
        containsAll(['lan', 'mesh']),
      );
      await search.save(search.choices.copyWith(available: false));
      expect(nearbyLocalPeers(search), isEmpty);
      expect(nearby.members, isEmpty);
      expect(search.choices.lan, isTrue);
      expect(search.choices.mesh, isTrue);
      expect(service.accounts[account.session!.accountId]!.available, isFalse);
      search.dispose();
    },
  );
  test('Bluetooth alone works with server publication and search disabled; profile only after selection', () async {
    var profiles = 0;
    nearby.localProfileLoader = (id) async {
      profiles++;
      return const MemberProfile(
        id: 'canonical-member',
        name: 'Verified member',
      );
    };
    nearby.updateLocalPeers([peer()], enabled: true);
    expect(nearby.members, hasLength(1));
    expect(api.searches, 0);
    expect(api.publications, 0);
    expect(profiles, 0);
    await nearby.loadProfile(nearby.members.single);
    expect(profiles, 1);
    expect(nearby.selectedProfile?.name, 'Verified member');
    nearby.tick();
    expect(nearby.selectedProfile, isNotNull);
  });
  test('Selected local profile renews after its original fix expires while the peer remains fresh', () async {
    var loads = 0;
    final renewal = Completer<MemberProfile>();
    nearby.localProfileLoader = (_) async {
      loads++;
      if (loads > 1) return renewal.future;
      return const MemberProfile(id: 'member', name: 'Verified member');
    };
    nearby.updateLocalPeers([peer()], enabled: true);
    await nearby.loadProfile(nearby.members.single);
    clock.advance(const Duration(seconds: 45));
    wall = wall.add(const Duration(seconds: 45));
    fix();
    nearby.updateLocalPeers([peer()], enabled: true);
    clock.advance(const Duration(seconds: 6));
    wall = wall.add(const Duration(seconds: 6));
    fix();
    nearby.tick();
    await settle();
    expect(nearby.members, hasLength(1));
    expect(loads, 2);
    expect(nearby.profileBusy, isTrue);
    expect(nearby.profileError, isNull);
    nearby.tick();
    expect(loads, 2, reason: 'One in-flight renewal');
    renewal.complete(const MemberProfile(id: 'member', name: 'Updated member'));
    await settle();
    expect(nearby.selectedProfile?.name, 'Updated member');
    nearby.updateLocalPeers([], enabled: true);
    nearby.tick();
    expect(nearby.selectedProfile, isNull);
    expect(nearby.profileError, NearbyFailure.profileUnavailable);
  });

  test('A profile response uses the current fix deadline instead of the stale clicked row', () async {
    final pending = Completer<MemberProfile>();
    nearby.localProfileLoader = (_) => pending.future;
    nearby.updateLocalPeers([
      peer()..['expiresNanos'] = clock.value! + 2000000000,
    ], enabled: true);
    final request = nearby.loadProfile(nearby.members.single);
    clock.advance(const Duration(seconds: 1));
    wall = wall.add(const Duration(seconds: 1));
    nearby.updateLocalPeers([peer()], enabled: true);
    pending.complete(
      const MemberProfile(id: 'member', name: 'Verified member'),
    );
    await request;
    clock.advance(const Duration(seconds: 2));
    wall = wall.add(const Duration(seconds: 2));
    fix();
    expect(nearby.selectedProfile?.name, 'Verified member');
  });

  test('A new server search does not discard an independently loaded local profile', () async {
    nearby.configureAutomatic(true, accountId: account.session!.accountId);
    await settle();
    nearby.localProfileLoader = (_) async =>
        const MemberProfile(id: 'member', name: 'Verified member');
    nearby.updateLocalPeers([peer()], enabled: true);
    await nearby.loadProfile(nearby.members.single);
    expect(nearby.selectedProfile, isNotNull);
    clock.advance(const Duration(seconds: 31));
    wall = wall.add(const Duration(seconds: 31));
    fix();
    await nearby.refresh(force: true);
    await settle();
    expect(api.searches, greaterThan(1));
    expect(nearby.members, hasLength(1));
    expect(nearby.selectedProfile?.name, 'Verified member');
  });

  test('An open local profile reloads after background handoff without another tap', () async {
    var loads = 0;
    nearby.localProfileLoader = (_) async {
      loads++;
      return MemberProfile(id: 'member', name: 'Profile $loads');
    };
    nearby.updateLocalPeers([peer(channel: 'aware')], enabled: true);
    await nearby.loadProfile(nearby.members.single);
    nearby.setForeground(false);
    expect(nearby.selectedProfile, isNull);
    expect(loads, 1, reason: 'No contact request while hidden');
    nearby.setForeground(true);
    await settle();
    expect(nearby.members, hasLength(1));
    expect(nearby.selectedProfile?.name, 'Profile 2');
    expect(nearby.profileError, isNull);
  });

  test(
    'A temporary own GPS outage reloads only the still-open local profile',
    () async {
      var loads = 0;
      nearby.localProfileLoader = (_) async {
        loads++;
        return MemberProfile(id: 'member', name: 'Profile $loads');
      };
      nearby.updateLocalPeers([peer(channel: 'aware')], enabled: true);
      await nearby.loadProfile(nearby.members.single);
      nearby.updatePosition(null);
      expect(nearby.selectedProfile, isNull);
      expect(loads, 1);
      fix();
      await settle();
      expect(nearby.selectedProfile?.name, 'Profile 2');
    },
  );

  test('Resume waits for an authenticated fresh peer and loads once when it returns', () async {
    var loads = 0;
    nearby.localProfileLoader = (_) async {
      loads++;
      return const MemberProfile(id: 'member', name: 'Verified member');
    };
    nearby.updateLocalPeers([peer()], enabled: true);
    await nearby.loadProfile(nearby.members.single);
    nearby.setForeground(false);
    nearby.updateLocalPeers([], enabled: true);
    nearby.setForeground(true);
    nearby.tick();
    await settle();
    expect(loads, 1);
    expect(nearby.selectedProfile, isNull);
    nearby.updateLocalPeers([peer(channel: 'aware')], enabled: true);
    nearby.updateLocalPeers([peer(channel: 'aware')], enabled: true);
    await settle();
    expect(loads, 2);
    expect(nearby.selectedProfile, isNotNull);
    expect(nearby.profileDiagnostics['profileResetReason'], 'lifecycle');
  });

  test('Closing an open profile or logging out cancels pending automatic restoration', () async {
    var loads = 0;
    nearby.localProfileLoader = (_) async {
      loads++;
      return const MemberProfile(id: 'member', name: 'Verified member');
    };
    nearby.updateLocalPeers([peer()], enabled: true);
    await nearby.loadProfile(nearby.members.single);
    nearby.setForeground(false);
    nearby.clearSelection();
    nearby.setForeground(true);
    await settle();
    expect(loads, 1);
    await nearby.loadProfile(nearby.members.single);
    nearby.setForeground(false);
    await account.logout();
    nearby.setForeground(true);
    nearby.updateLocalPeers([peer()], enabled: true);
    await settle();
    expect(loads, 2);
    expect(nearby.selectedId, isNull);
    expect(nearby.selectedProfile, isNull);
  });

  test(
    'A response from before handoff cannot overwrite the resumed selection',
    () async {
      final old = Completer<MemberProfile>();
      var loads = 0;
      nearby.localProfileLoader = (_) async {
        loads++;
        if (loads == 1) return old.future;
        return const MemberProfile(id: 'member', name: 'Current profile');
      };
      nearby.updateLocalPeers([peer()], enabled: true);
      final request = nearby.loadProfile(nearby.members.single);
      nearby.setForeground(false);
      nearby.setForeground(true);
      await settle();
      expect(nearby.selectedProfile?.name, 'Current profile');
      old.complete(const MemberProfile(id: 'member', name: 'Obsolete profile'));
      await request;
      expect(nearby.selectedProfile?.name, 'Current profile');
    },
  );

  test('A failed resumed request requires explicit retry and never loops on polling', () async {
    var loads = 0;
    nearby.localProfileLoader = (_) async {
      loads++;
      if (loads == 2) throw StateError('unavailable');
      return const MemberProfile(id: 'member', name: 'Verified member');
    };
    nearby.updateLocalPeers([peer()], enabled: true);
    await nearby.loadProfile(nearby.members.single);
    nearby.setForeground(false);
    nearby.setForeground(true);
    await settle();
    for (var i = 0; i < 5; i++) {
      nearby.updateLocalPeers([peer()], enabled: true);
      nearby.tick();
    }
    expect(loads, 2);
    expect(nearby.profileError, NearbyFailure.profileUnavailable);
    await nearby.loadProfile(nearby.members.single);
    expect(loads, 3);
    expect(nearby.selectedProfile, isNotNull);
  });

  test('Wi-Fi alone and Bluetooth plus Wi-Fi produce one canonical member', () {
    nearby.updateLocalPeers([peer(channel: 'wifi')], enabled: true);
    expect(nearby.members.single.channels, {'wifi'});
    nearby.updateLocalPeers([
      peer(),
      peer(channel: 'wifi', id: '8000000000000002'),
    ], enabled: true);
    expect(nearby.members, hasLength(1));
    expect(nearby.members.single.channels, {'wifi', 'bluetooth'});
    expect(api.searches, 0);
  });
  test('Hybrid uses canonical server peer ID; same names never merge different members', () async {
    final server = NearbyMember(
      id: 'server-marker',
      peerId: peerId,
      channels: const {'server'},
      name: 'Verified member',
      chapterId: '67890',
      chapterName: 'Test chapter',
      latitude: 50.95,
      longitude: 7.12,
      accuracy: 20,
      observedAt: wall,
      expiresAt: wall.add(const Duration(seconds: 100)),
      expiry: clock.after(100),
    );
    api.results = [server];
    nearby.configureAutomatic(true, accountId: account.session!.accountId);
    await nearby.refresh(force: true);
    await settle();
    nearby.updateLocalPeers([
      peer(),
      peer(channel: 'wifi', id: '8000000000000002'),
    ], enabled: true);
    expect(nearby.members, hasLength(1));
    expect(nearby.members.single.channels, {'server', 'wifi', 'bluetooth'});
    final other = peer(id: '8000000000000003')
      ..['peerId'] = List.filled(64, 'b').join();
    nearby.updateLocalPeers([peer(), other], enabled: true);
    expect(nearby.members, hasLength(2));
  });
  test('Unpositioned verified member appears once across aliases while distinct same-name members remain separate', () async {
    final service = MemorySearchService()
      ..accounts[account.session!.accountId] = const SearchChoices(
        wifi: true,
        bluetooth: true,
      );
    final search = MemberSearchController(service, account, nearby);
    await settle();
    final bluetooth = peer()..remove('latitude');
    final wifi = peer(channel: 'wifi', id: '8000000000000002')
      ..remove('latitude');
    final other = peer(id: '8000000000000003')
      ..['peerId'] = List.filled(64, 'b').join()
      ..remove('latitude');
    search.runtime = {
      'peers': [bluetooth, wifi, other],
    };
    final rows = nearbyLocalPeers(search);
    expect(rows, hasLength(2));
    expect((rows.first['channels'] as List).toSet(), {'bluetooth', 'wifi'});
    search.dispose();
  });
  test('Expired fixes, absent coordinates, inaccurate and unauthenticated devices never create markers', () {
    for (final mutate in <void Function(Map<Object?, Object?>)>[
      (p) => p.remove('latitude'),
      (p) => p['accuracy'] = 100.01,
      (p) => p['status'] = {'bluetooth': 'disconnected'},
      (p) => p['expiresNanos'] = clock.value! - 1,
      (p) => p['expiresNanos'] = clock.value! + 61000000000,
    ]) {
      final p = peer();
      mutate(p);
      nearby.updateLocalPeers([p], enabled: true);
      expect(nearby.members, isEmpty);
    }
    nearby.updateLocalPeers([peer()], enabled: true);
    clock.advance(const Duration(seconds: 51));
    wall = wall.add(const Duration(seconds: 51));
    fix();
    expect(nearby.members, isEmpty);
  });
  test('Channel shutdown and logout clear local markers and delayed profile results', () async {
    final pending = Completer<MemberProfile>();
    nearby.localProfileLoader = (_) => pending.future;
    nearby.updateLocalPeers([peer()], enabled: true);
    final request = nearby.loadProfile(nearby.members.single);
    nearby.updateLocalPeers(const [], enabled: false);
    nearby.tick();
    expect(nearby.members, isEmpty);
    pending.complete(const MemberProfile(id: 'old', name: 'Old profile'));
    await request;
    expect(nearby.selectedProfile, isNull);
    nearby.updateLocalPeers([peer()], enabled: true);
    await account.logout();
    expect(nearby.members, isEmpty);
  });
}
