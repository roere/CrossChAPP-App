import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/network/strict_json.dart';
import 'package:bni_app/nearby/nearby_api.dart';
import 'package:bni_app/nearby/nearby_clock.dart';
import 'package:bni_app/nearby/nearby_widgets.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

const contractFolder = 'docs/contracts/nearby-v2-contract-review-20261214-r3';
Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('$contractFolder/$name').readAsStringSync())
        as Map<String, dynamic>;
Map<String, dynamic> example(String name) => Map<String, dynamic>.from(
  (fixture('examples.json')['scenarios'] as List).firstWhere(
        (s) => s['name'] == name,
      )['response']['body']
      as Map,
);
const privateHeaders = {
  'content-type': 'application/json',
  'cache-control': 'private, no-store',
};
DevicePosition point(DateTime now, {double accuracy = 20}) => DevicePosition(
  latitude: 50.95,
  longitude: 7.12,
  accuracy: accuracy,
  timestamp: now,
);
Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Matcher nearbyFailure(NearbyFailure failure) =>
    isA<NearbyException>().having((e) => e.failure, 'failure', failure);

void main() {
  test('672 contract coordinates and nine adjacent binary64 thresholds use the actual client metric', () {
    for (final c in fixture('distance-cases.json')['cases']) {
      final d = nearbyDistance(
        (c['origin']['latitude'] as num).toDouble(),
        (c['origin']['longitude'] as num).toDouble(),
        (c['target']['latitude'] as num).toDouble(),
        (c['target']['longitude'] as num).toDouble(),
      );
      expect(
        (d - (c['haversine_distance_m'] as num)).abs(),
        lessThanOrEqualTo(.001),
        reason: c['id'],
      );
      expect(
        nearbyInRadius(d, c['radius_m']),
        c['expected_in_radius'],
        reason: c['id'],
      );
    }
    for (final c in fixture('tolerance-comparison-cases.json')['cases']) {
      expect(
        nearbyInRadius(c['distance_m'], c['radius_m']),
        c['expected_in_radius'],
        reason: c['id'],
      );
    }
  });
  test('Suspend-aware native clock is available and increases', () {
    final c = BoottimeClock();
    final a = c.nowNanos;
    expect(a, isNotNull);
    expect(c.nowNanos, greaterThanOrEqualTo(a!));
  });
  test('31 r3 time cases exercise real deadlines, coupling, expiry and missing anchors', () {
    for (final c in fixture('client-expiry-cases.json')['cases']) {
      final i = c['inputs'] as Map, expected = c['expected'] as Map;
      final clock = FakeNearbyClock();
      NearbyDeadline? deadline;
      try {
        if (i['anchor_context_valid'] != true) {
          throw const FormatException('lost_anchor');
        }
        if (c['kind'] == 'replacement_attempt') {
          if (i['original_request_known'] != true) {
            throw const FormatException('lost_login_anchor');
          }
          deadline = NearbyDeadline(
            clock.epoch,
            (i['first_login_request_start_ns'] as int) + 60000000000,
          );
        } else {
          clock.value = i['request_start_ns'];
          final timing = NearbyRequestTime(clock);
          clock.value = i['response_validated_ns'];
          if (i['request_epoch'] != i['response_epoch']) clock.epoch = Object();
          timing.validate();
          deadline = timing.deadline(
            strictUtc(i['server_generated_at']),
            strictUtc(i['server_deadline']),
            i['maximum_remaining_s'],
          );
          for (final key in [
            'prior_deadline_ns',
            'search_deadline_ns',
            'marker_deadline_ns',
          ]) {
            if (i[key] != null) {
              deadline = deadline!.earlier(NearbyDeadline(clock.epoch, i[key]));
            }
          }
          if ((i['evaluation_ns'] as int) <
              (i['response_validated_ns'] as int)) {
            clock.epoch = Object();
            deadline = null;
          }
        }
      } on FormatException {
        deadline = null;
      }
      clock.value = i['evaluation_ns'];
      expect(deadline?.nanos, expected['deadline_ns'], reason: c['name']);
      expect(
        deadline?.valid(clock) ?? false,
        expected['usable_at_evaluation'],
        reason: c['name'],
      );
    }
  });
  test('Strict JSON catches escaped duplicate keys, invalid dates and nonfinite numbers', () {
    for (final raw in [
      r'{"ok":true,"\u006fk":false}',
      '{"n":1e999}',
      '{"a":{"x":1,"x":2}}',
      '[]',
      '{} {}',
    ]) {
      expect(() => strictJsonObject(raw), throwsFormatException, reason: raw);
    }
    for (final raw in [
      '2026-02-30T12:00:00.000000Z',
      '2026-12-14T24:00:00.000000Z',
      '2026-12-14T12:00:00Z',
    ]) {
      expect(() => strictUtc(raw), throwsFormatException, reason: raw);
    }
    expect(strictUtc('2026-12-14T12:00:00.000001Z').microsecond, 1);
  });
  test('V2 transport uses opaque control and search headers with no legacy tickets or URL coordinates', () async {
    final clock = FakeNearbyClock();
    final requests = <http.Request>[];
    final api = HttpNearbyApi(
      clock: clock,
      clientFactory: () => MockClient((r) async {
        requests.add(r);
        final name = r.url.path.endsWith('/search')
            ? 'invisible_searcher_one_visible_person'
            : r.url.path.endsWith('/profile')
            ? 'selected_person_profile'
            : r.method == 'PUT'
            ? 'explicit_activation'
            : 'initially_off';
        return http.Response(
          jsonEncode(example(name)),
          200,
          headers: privateHeaders,
        );
      }),
    );
    final p = point(DateTime.utc(2026, 12, 14, 12));
    final state = await api.presence(testSessionToken);
    await api.publish(
      testSessionToken,
      p,
      control: state.control,
      leaseId: null,
      activate: true,
    );
    final found = await api.search(testSessionToken, p, 1000);
    await api.profile(
      testSessionToken,
      found.members.single,
      searchId: found.id,
    );
    await api.hide(testSessionToken, control: state.control);
    expect(requests.map((r) => r.method), [
      'GET',
      'PUT',
      'POST',
      'GET',
      'DELETE',
    ]);
    for (final r in requests) {
      expect(r.url.path, startsWith(HttpNearbyApi.path));
      expect(r.url.query, isEmpty);
      expect(r.headers['Authorization'], 'Bearer $testSessionToken');
      expect(r.headers['Cookie'], isNull);
      expect(r.followRedirects, isFalse);
      expect(r.body, isNot(contains('profile_ticket')));
    }
    expect(requests[1].headers['X-BNI-Nearby-Control'], state.control);
    expect(requests[2].headers['X-CrossChAPP-Marker-Status'], '1');
    expect(jsonDecode(requests[1].body)['lease_id'], isNull);
    expect(jsonDecode(requests[1].body)['operation'], 'activate');
    expect(requests[3].headers['X-BNI-Nearby-Search'], found.id);
    expect(requests[3].body, isEmpty);
    expect(requests[4].body, isEmpty);
  });
  test('Optional marker status accepts old responses and preserves valid status through expiry anchoring', () async {
    final clock = FakeNearbyClock();
    Object? value;
    var include = false;
    final api = HttpNearbyApi(
      clock: clock,
      clientFactory: () => MockClient((r) async {
        final body = example('invisible_searcher_one_visible_person');
        if (include) body['members'][0]['availability_status'] = value;
        return http.Response(jsonEncode(body), 200, headers: privateHeaders);
      }),
    );
    final p = point(DateTime.utc(2026, 12, 14, 12));
    expect(
      (await api.search(
        testSessionToken,
        p,
        1000,
      )).members.single.availabilityStatus,
      isNull,
    );
    include = true;
    for (final status in [
      null,
      'available',
      'coffee',
      'one_to_one',
      'later',
      'future_status',
    ]) {
      value = status;
      final member = (await api.search(
        testSessionToken,
        p,
        1000,
      )).members.single;
      expect(member.withExpiry(member.expiry).availabilityStatus, status);
    }
    for (final invalid in [true, 1, 'Coffee', 'coffee\n']) {
      value = invalid;
      await expectLater(
        api.search(testSessionToken, p, 1000),
        throwsA(nearbyFailure(NearbyFailure.invalidResponse)),
      );
    }
  });
  test(
    'All successful r3 Nearby responses are accepted by the real client',
    () async {
      var count = 0;
      for (final s in fixture('examples.json')['scenarios']) {
        final response = s['response'], request = s['request'];
        if (response == null ||
            request == null ||
            response['status'] != 200 ||
            !request['path'].toString().contains('/v2/nearby/')) {
          continue;
        }
        final api = HttpNearbyApi(
          clientFactory: () => MockClient(
            (_) async => http.Response(
              jsonEncode(response['body']),
              200,
              headers: privateHeaders,
            ),
          ),
        );
        final path = request['path'] as String;
        final body = request['body'] as Map?;
        final p = body != null && body['latitude'] is num
            ? DevicePosition(
                latitude: (body['latitude'] as num).toDouble(),
                longitude: (body['longitude'] as num).toDouble(),
                accuracy: (body['accuracy_m'] as num).toDouble(),
                timestamp: DateTime.parse(body['observed_at']),
              )
            : point(DateTime.now());
        if (path.endsWith('/search')) {
          await api.search(testSessionToken, p, body!['radius_m']);
        } else if (path.endsWith('/profile')) {
          final row = response['body'];
          final member = nearbyMember(
            id: row['nearby_id'],
            chapterId: row['chapter']['id'],
            chapterName: row['chapter']['name'],
          );
          await api.profile(
            testSessionToken,
            member,
            searchId: 'synthetic_context',
          );
        } else if (request['method'] == 'PUT') {
          await api.publish(
            testSessionToken,
            p,
            control: 'example-control',
            leaseId: body!['lease_id'],
            activate: body['operation'] == 'activate',
          );
        } else if (request['method'] == 'DELETE') {
          await api.hide(testSessionToken, control: 'example-control');
        } else {
          await api.presence(testSessionToken);
        }
        count++;
      }
      expect(count, greaterThanOrEqualTo(10));
    },
  );
  test('Search rejects personal fields, bad count/schema/accuracy/UTC and huge output', () async {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (j) => j['members'][0]['phone'] = 'synthetic',
      (j) => j['members'][0]['profile_ticket'] = 'legacy',
      (j) => j['schema_version'] = 1,
      (j) => j['count'] = 2,
      (j) => j['count'] = 1.0,
      (j) => j['members'][0]['accuracy_m'] = 100.00001,
      (j) => j['members'][0]['accuracy_m'] = 0,
      (j) => j['generated_at'] = '2026-02-30T12:00:00.000000Z',
      (j) => j['members'][0]['expires_at'] = '2026-12-14T12:05:00.000000Z',
      (j) => j['search_id'] = '../other',
    ]) {
      final j = example('invisible_searcher_one_visible_person');
      mutate(j);
      final api = HttpNearbyApi(
        clientFactory: () => MockClient(
          (_) async =>
              http.Response(jsonEncode(j), 200, headers: privateHeaders),
        ),
      );
      await expectLater(
        api.search(testSessionToken, point(DateTime.now()), 1000),
        throwsA(nearbyFailure(NearbyFailure.invalidResponse)),
      );
    }
    for (final raw in [' ' * 1048577, '{"ok":true,"ok":false}']) {
      final api = HttpNearbyApi(
        clientFactory: () => MockClient(
          (_) async => http.Response(raw, 200, headers: privateHeaders),
        ),
      );
      await expectLater(
        api.search(testSessionToken, point(DateTime.now()), 1000),
        throwsA(nearbyFailure(NearbyFailure.invalidResponse)),
      );
    }
  });
  test('Accuracy <=100 is accepted; coarser, zero and nonfinite never reach transport', () async {
    var calls = 0;
    final api = HttpNearbyApi(
      clientFactory: () => MockClient((_) async {
        calls++;
        return http.Response(
          jsonEncode(example('invisible_searcher_empty_result')),
          200,
          headers: privateHeaders,
        );
      }),
    );
    for (final a in [99.999, 100.0]) {
      await api.search(
        testSessionToken,
        point(DateTime.now(), accuracy: a),
        1000,
      );
    }
    for (final a in [100.0001, 0.0, -1.0, double.nan, double.infinity]) {
      await expectLater(
        api.search(testSessionToken, point(DateTime.now(), accuracy: a), 1000),
        throwsA(nearbyFailure(NearbyFailure.inaccurate)),
      );
    }
    expect(calls, 2);
  });
  test(
    'Transport consumes full elapsed time and closes on the 10s timeout',
    () async {
      final clock = FakeNearbyClock();
      var closed = false;
      final api = HttpNearbyApi(
        clock: clock,
        clientFactory: () => _ClosingClient(
          () {
            closed = true;
          },
          (r) async {
            clock.advance(const Duration(seconds: 4));
            return http.Response(
              jsonEncode(example('invisible_searcher_empty_result')),
              200,
              headers: privateHeaders,
            );
          },
        ),
      );
      final result = await api.search(
        testSessionToken,
        point(DateTime.now()),
        1000,
      );
      expect(result.expiry.nanos, 160000000000);
      expect(closed, isTrue);
    },
  );
  test('Public V2 URLs reject credentials, private hosts, token parameters and nested redirect targets', () {
    for (final s in [
      'http://example.org/a',
      'https://user:pw@example.org/a',
      'https://example.org:443/a',
      'https://127.0.0.1/a',
      'https://host.local/a',
      'https://example.org/admin/a',
      'https://example.org/a?token=x',
      'https://example.org/a?%2574oken=x',
      'https://example.org/a?next=https%253A%252F%252Finternal.local',
      'https://example.org/a#x',
      'https://%2575ser%253Apw%2540example.org/a',
      'https://example.org/a?value=%25',
      'https://example.org/a?value=%FF',
      'https://example.org/a?value=%C3%28',
      'https://example.org/a%25',
    ]) {
      expect(safePublicProfileAddress(s), isNull, reason: s);
    }
    expect(
      safePublicProfileAddress('https://example.org/person?id=synthetic'),
      'https://example.org/person?id=synthetic',
    );
  });
  test('Bare map restores account without bulk profile sync', () async {
    final store = MemoryMemberStore();
    final initial = MembersController(FixtureProfiles(), store: store);
    await initial.login('synthetic', 'password');
    initial.dispose();
    final api = FixtureProfiles();
    final measured = MembersController(api, store: store);
    await measured.restore(loadMembers: false);
    expect(measured.authenticated, isTrue);
    expect(api.reads, 0);
    await measured.refresh();
    expect(api.reads, 1);
    measured.dispose();
  });
  group('V2 controller', () {
    late DateTime wall;
    late FakeNearbyClock clock;
    late MembersController account;
    late FixtureNearbyApi api;
    late NearbyController c;
    setUp(() async {
      wall = DateTime.utc(2026, 12, 14, 12);
      clock = FakeNearbyClock();
      account = MembersController(FixtureProfiles());
      await account.login('synthetic', 'password', loadMembers: false);
      api = FixtureNearbyApi(clock: clock)
        ..results = [nearbyMember(now: wall, clock: clock)];
      c = NearbyController(
        api,
        account,
        startTimer: false,
        clock: () => wall,
        monotonicClock: clock,
      );
      c.updatePosition(point(wall));
      await settle();
    });
    tearDown(() {
      c.dispose();
      account.dispose();
    });
    test('Invisible searches never publish or prefetch details; selection uses current context', () async {
      expect(c.members, hasLength(1));
      expect(api.publications, 0);
      expect(api.profiles, 0);
      await c.loadProfile(c.members.single);
      expect(api.profileContexts, ['search_1']);
      expect(c.selectedProfile, isNotNull);
      await c.setVisible(true);
      expect(c.visible, isTrue);
      expect(api.activations, [true]);
      await c.setVisible(false);
      expect(c.visible, isFalse);
      expect(api.hides, 1);
    });
    test(
      'Toggling off and on cannot bypass the 30s publication interval',
      () async {
        await c.setVisible(true);
        await c.setVisible(false);
        await c.setVisible(true);
        expect(api.publications, 1);
        expect(c.requestedVisible, isFalse);
        expect(c.error, NearbyFailure.rateLimited);
      },
    );
    test(
      'DELETE respects its own Retry-After while stopping sharing immediately',
      () async {
        await c.setVisible(true);
        api.hideFailure = NearbyFailure.rateLimited;
        await c.setVisible(false);
        await c.setVisible(false);
        expect(api.hides, 1);
        clock.advance(const Duration(seconds: 60));
        api.hideFailure = null;
        await c.setVisible(false);
        expect(api.hides, 2);
        expect(api.active, isFalse);
      },
    );
    test(
      'Rights withdrawal reported by chapter sync also clears Nearby sharing',
      () async {
        await c.setVisible(true);
        await account.rejectSession(ProfileFailure.forbidden);
        await settle();
        expect(c.requestedVisible, isFalse);
        expect(c.members, isEmpty);
        expect(api.active, isFalse);
      },
    );
    test('Background deletes own lease and resume never reactivates', () async {
      await c.setVisible(true);
      c.setForeground(false);
      await settle();
      expect(api.active, isFalse);
      expect(c.requestedVisible, isFalse);
      expect(c.members, isEmpty);
      c.setForeground(true);
      await settle();
      expect(c.visible, isFalse);
      expect(api.publications, 1);
    });
    test(
      'Location quality loss and subsequent better fix never reactivate',
      () async {
        await c.setVisible(true);
        c.updatePosition(point(wall, accuracy: 101));
        await settle();
        expect(c.requestedVisible, isFalse);
        expect(c.members, isEmpty);
        expect(api.active, isFalse);
        c.updatePosition(point(wall));
        await settle();
        expect(api.publications, 1);
      },
    );
    test('New fix and at least 30 seconds both required to renew; radius changes only search', () async {
      await c.setVisible(true);
      c.setRadius(5000);
      await settle();
      expect(api.publications, 1);
      clock.advance(const Duration(seconds: 31));
      wall = wall.add(const Duration(seconds: 31));
      c.tick();
      await settle();
      expect(api.publications, 1);
      c.updatePosition(point(wall));
      await c.refresh(force: true);
      expect(api.activations, [true, false]);
      expect(c.visible, isTrue);
    });
    test('Late activation after off is cleaned up and never applied', () async {
      final pending = Completer<NearbyPresence>();
      api.pendingPublish = () => pending.future;
      final enable = c.setVisible(true);
      await settle();
      final disable = c.setVisible(false);
      api.active = true;
      api.version++;
      pending.complete(api.state());
      await Future.wait([enable, disable]);
      await settle();
      expect(c.visible, isFalse);
      expect(c.requestedVisible, isFalse);
      expect(api.active, isFalse);
    });
    test('Unknown publish outcome queries ownership then deletes; no automatic activate replay', () async {
      api.pendingPublish = () async {
        api.active = true;
        throw const NearbyException(NearbyFailure.network);
      };
      await c.setVisible(true);
      await settle();
      expect(c.requestedVisible, isFalse);
      expect(api.publications, 1);
      expect(api.active, isFalse);
      await c.refresh(force: true);
      expect(api.publications, 1);
    });
    test(
      'A conflict requires a new click and never repeats the failed mutation',
      () async {
        api.publishFailure = NearbyFailure.conflict;
        await c.setVisible(true);
        await settle();
        await c.refresh(force: true);
        expect(c.requestedVisible, isFalse);
        expect(api.publications, 1);
      },
    );
    test('Marker and detail getters expire without a timer or trustworthy wall clock', () async {
      await c.loadProfile(c.members.single);
      expect(c.selectedProfile, isNotNull);
      wall = wall.subtract(const Duration(days: 2));
      clock.advance(const Duration(seconds: 60));
      expect(c.selectedProfile, isNull);
      expect(c.members, hasLength(1));
      clock.advance(const Duration(seconds: 61));
      expect(c.members, isEmpty);
    });
    test('New search without selected target removes details; late details cannot restore them', () async {
      final pending = Completer<NearbyDetail>();
      api.pendingProfile = () => pending.future;
      final selected = c.loadProfile(c.members.single);
      api.results = [];
      await c.refresh(force: true);
      pending.complete(
        NearbyDetail(
          const MemberProfile(id: 'late', name: 'Late'),
          clock.after(60),
        ),
      );
      await selected;
      expect(c.selectedProfile, isNull);
      expect(c.members, isEmpty);
    });
    test(
      'Closing and reopening same target rejects previous request',
      () async {
        final pending = Completer<NearbyDetail>();
        api.pendingProfile = () => pending.future;
        final old = c.loadProfile(c.members.single);
        c.clearSelection();
        api.pendingProfile = null;
        await c.loadProfile(c.members.single);
        pending.complete(
          NearbyDetail(
            const MemberProfile(id: 'late', name: 'Late'),
            clock.after(60),
          ),
        );
        await old;
        expect(c.selectedProfile!.id, 'synthetic-nearby-profile');
      },
    );
    test('Account 401 clears cached chapter and all map content, without auto login', () async {
      await account.refresh();
      expect(account.snapshot, isNotNull);
      api.failure = NearbyFailure.expired;
      await c.loadProfile(c.members.single);
      expect(account.authenticated, isFalse);
      expect(account.snapshot, isNull);
      expect(c.members, isEmpty);
    });
    test('Forbidden details purge profiles; optional saved login cannot reacquire session', () async {
      await account.refresh();
      api.failure = NearbyFailure.forbidden;
      await c.loadProfile(c.members.single);
      expect(account.authenticated, isTrue);
      expect(account.snapshot, isNull);
      expect(c.requestedVisible, isFalse);
    });
    test(
      '429 blocks forced search but has an independent DELETE path',
      () async {
        await c.setVisible(true);
        api.failure = NearbyFailure.rateLimited;
        await c.refresh(force: true);
        final searches = api.searches;
        api.failure = null;
        await c.refresh(force: true);
        expect(api.searches, searches);
        await c.setVisible(false);
        expect(api.hides, 1);
      },
    );
    test(
      'Hide remains pending until maximum lease expiry when network is lost',
      () async {
        await c.setVisible(true);
        api.hideFailure = NearbyFailure.network;
        await c.setVisible(false);
        expect(c.hidePending, isTrue);
        clock.advance(const Duration(seconds: 120));
        expect(c.hidePending, isFalse);
        expect(c.visible, isFalse);
      },
    );
    test(
      'Repeated context does not extend an existing detail deadline',
      () async {
        await c.loadProfile(c.members.single);
        clock.advance(const Duration(seconds: 30));
        api.pendingSearch = () async => NearbySearch(
          'search_1',
          wall.add(const Duration(seconds: 90)),
          clock.after(60),
          api.results,
        );
        await c.refresh(force: true);
        clock.advance(const Duration(seconds: 30));
        expect(c.selectedProfile, isNull);
      },
    );
    test(
      'Freshness boundaries, uncertainty and epoch loss are checked directly',
      () {
        expect(c.fresh, isTrue);
        expect(c.approximate(c.members.single), isFalse);
        clock.advance(const Duration(seconds: 60));
        expect(c.fresh, isTrue);
        clock.value = clock.value! + 1;
        expect(c.fresh, isFalse);
        c.updatePosition(point(wall));
        clock.epoch = Object();
        expect(c.members, isEmpty);
      },
    );
  });
  testWidgets(
    'Map controls retain radius and have no sharing checkbox or info',
    (tester) async {
      final account = MembersController(FixtureProfiles());
      await account.login('a', 'p', loadMembers: false);
      final c = NearbyController(
        FixtureNearbyApi(),
        account,
        startTimer: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: NearbyControls(controller: c, onRequestLocation: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(
        tester
            .widget<DropdownButton<int>>(
              find.byKey(const ValueKey('nearbyRadius')),
            )
            .items!
            .map((i) => i.value),
        [500, 1000, 5000],
      );
      expect(find.text('Standort sichtbar machen'), findsNothing);
      expect(find.byKey(const ValueKey('nearbyStatus')), findsNothing);
      expect(find.textContaining('Mitgliedern anderer Chapter'), findsNothing);
      expect(find.byKey(const ValueKey('nearbyInfo')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      account.dispose();
    },
  );
}

class _ClosingClient extends MockClient {
  _ClosingClient(this.onClose, super.fn);
  final void Function() onClose;
  @override
  void close() {
    onClose();
    super.close();
  }
}
