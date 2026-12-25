import 'dart:async';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/member_directory_widgets.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/member_status.dart';
import 'package:bni_app/nearby/nearby_api.dart';
import 'package:bni_app/nearby/nearby_clusters.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/nearby/nearby_widgets.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_crowd_fixtures.dart';
import 'support/nearby_fixtures.dart';

MapCamera camera(double zoom) => MapCamera(
  crs: const Epsg3857(),
  center: const LatLng(50.95, 7.12),
  zoom: zoom,
  rotation: 0,
  nonRotatedSize: const Size(800, 600),
  maxZoom: 19,
);

void main() {
  final clock = FakeNearbyClock(), now = DateTime.utc(2026, 12, 16, 23);
  test(
    '240 and 500 positions survive grouping, zoom and reversed API order',
    () {
      for (final count in [240, 500]) {
        final rows = nearbyCrowd(count, clock: clock, now: now);
        final wide = clusterNearbyMembers(rows, camera(12));
        final close = clusterNearbyMembers(rows, camera(19));
        expect(wide.length, lessThan(close.length));
        for (final zoom in [5.0, 12.0, 16.0, 19.0]) {
          final groups = clusterNearbyMembers(rows, camera(zoom));
          expect(
            groups.expand((g) => g.members).map((m) => m.id).toSet(),
            rows.map((m) => m.id).toSet(),
          );
          final reverse = clusterNearbyMembers(
            rows.reversed.toList(),
            camera(zoom),
          );
          expect(
            groups.map((g) => g.members.map((m) => m.id).toList()).toList(),
            reverse.map((g) => g.members.map((m) => m.id).toList()).toList(),
          );
        }
      }
    },
  );
  test(
    'Singles keep exact coordinates and grouping is independent of panning',
    () {
      final rows = nearbyCrowd(50, clock: clock, now: now);
      final groups = clusterNearbyMembers(rows, camera(19));
      expect(groups, hasLength(rows.length));
      for (final g in groups) {
        expect(g.point.latitude, g.members.single.latitude);
        expect(g.point.longitude, g.members.single.longitude);
      }
      final shifted = clusterNearbyMembers(
        rows,
        camera(19).withPosition(center: const LatLng(51, 8)),
      );
      expect(shifted.map((g) => g.id), groups.map((g) => g.id));
    },
  );
  test('Date-line neighbours have a nearby group centre, not Greenwich', () {
    final rows = [
      nearbyMember(latitude: 0, longitude: 179.9999, id: 'a', clock: clock),
      nearbyMember(latitude: 0, longitude: -179.9999, id: 'b', clock: clock),
    ];
    final groups = clusterNearbyMembers(rows, camera(16));
    expect(groups, hasLength(1));
    expect(groups.single.point.longitude.abs(), closeTo(180, .001));
    expect(groups.single.point.longitude.abs(), lessThanOrEqualTo(180));
  });
  test(
    'Cluster tap can separate positions or directly list a crowded venue',
    () {
      final rows = [
        nearbyMember(latitude: 50.95, id: 'a', clock: clock),
        nearbyMember(latitude: 50.9505, id: 'b', clock: clock),
      ];
      final group = clusterNearbyMembers(rows, camera(16)).single;
      final zoom = nearbyClusterExpansionZoom(group, camera(16));
      expect(zoom, greaterThan(16));
      expect(clusterNearbyMembers(rows, camera(zoom!)), hasLength(2));
      final crowd = clusterNearbyMembers(
        nearbyCrowd(500, clock: clock, now: now, samePosition: true),
        camera(16),
      ).single;
      expect(nearbyClusterExpansionZoom(crowd, camera(16)), isNull);
      expect(nearbyClusterExpansionZoom(group, camera(19)), isNull);
      expect(clusterNearbyMembers([], camera(16)), isEmpty);
    },
  );

  group('Nearby presentation', () {
    late MembersController account;
    late NearbyController nearby;
    late FixtureNearbyApi api;
    late FakeNearbyClock clock;
    late DateTime now;
    Future<void> initialise() async {
      clock = FakeNearbyClock();
      now = DateTime.now().toUtc();
      account = MembersController(FixtureProfiles());
      await account.login('synthetic', 'synthetic', loadMembers: false);
      api = FixtureNearbyApi(clock: clock);
      nearby = NearbyController(
        api,
        account,
        clock: () => now,
        monotonicClock: clock,
        startTimer: false,
      );
    }

    tearDown(() {
      nearby.dispose();
      account.dispose();
    });

    Future<void> start(
      WidgetTester tester,
      List<NearbyMember> rows, {
      MemberSearchController? local,
      MapController? map,
      String language = 'de',
    }) async {
      api.results = rows;
      nearby.updatePosition(
        DevicePosition(
          latitude: 50.95,
          longitude: 7.12,
          accuracy: 10,
          timestamp: now,
        ),
      );
      await nearby.refresh(force: true);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: FlutterMap(
                    mapController: map,
                    options: const MapOptions(
                      initialCenter: LatLng(50.951, 7.121),
                      initialZoom: 16,
                      maxZoom: 19,
                    ),
                    children: [NearbyMarkers(controller: nearby)],
                  ),
                ),
                NearbyControls(
                  controller: nearby,
                  localSearch: local,
                  onRequestLocation: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Compact pin has no permanent name card; only tap loads profile',
      (tester) async {
        await initialise();
        await start(
          tester,
          nearbyCrowd(1, clock: clock, now: now, samePosition: true),
        );
        expect(find.text('Testperson 001'), findsNothing);
        final marker = find.byKey(
          const ValueKey('nearbyMarker-00000000000000000000000000000000'),
        );
        expect(tester.getSize(marker), const Size(44, 48));
        expect(api.profiles, 0);
        await tester.tap(marker);
        await tester.pumpAndSettle();
        expect(find.text('Testperson 001'), findsOneWidget);
        expect(find.text('Testchapter 1'), findsOneWidget);
        expect(find.text('Erst nach Antippen'), findsOneWidget);
        expect(api.profiles, 1);
        await tester.ensureVisible(find.text('Schließen'));
        await tester.tap(find.text('Schließen'));
        await tester.pumpAndSettle();
        expect(nearby.selectedProfile, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'Opening an actual map pin shows each profile status to the right of the name on a phone',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await initialise();
        var requests = 0;
        for (final (status, label, icon) in [
          ('available', 'Verfügbar', Icons.check_circle_outline),
          ('coffee', 'Zeit für einen Kaffee', Icons.local_cafe_outlined),
          ('one_to_one', 'Zeit für ein 1-2-1', Icons.people_outline),
          ('later', 'Kontaktier mich gerne später', Icons.schedule),
        ]) {
          api.pendingProfile = () async => NearbyDetail(
            MemberProfile(
              id: 'synthetic-nearby-profile',
              name: 'Nähe Beispiel',
              availabilityStatus: status,
            ),
            fixtureDeadline(clock, 60),
          );
          await start(tester, [nearbyMember(now: now, clock: clock)]);
          expect(api.profiles, requests);
          await tester.tap(
            find.byKey(const ValueKey('nearbyMarker-$nearbyTestId')),
          );
          await tester.pumpAndSettle();
          requests++;
          expect(api.profiles, requests);
          expect(find.byType(MemberProfileDetails), findsOneWidget);
          final badge = find.byKey(const ValueKey('memberStatus'));
          final name = find.descendant(
            of: find.byType(MemberStatus),
            matching: find.text('Nähe Beispiel'),
          );
          expect(
            find.descendant(of: badge, matching: find.text(label)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: badge, matching: find.byIcon(icon)),
            findsOneWidget,
          );
          expect(find.text('Status:'), findsNothing);
          expect(
            tester.getRect(badge).left,
            greaterThan(tester.getRect(name).right),
          );
          expect(
            tester.getCenter(badge).dy,
            closeTo(tester.getCenter(name).dy, 2),
          );
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text('Schließen'));
          await tester.tap(find.text('Schließen'));
          await tester.pumpAndSettle();
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'The shared map profile keeps loading, retry, actions and expiry in the same view',
      (tester) async {
        await initialise();
        final pending = Completer<NearbyDetail>();
        api.pendingProfile = () => pending.future;
        await start(tester, [
          nearbyMember(now: now, clock: clock, availabilityStatus: 'coffee'),
        ]);
        expect(api.profiles, 0);
        await tester.tap(
          find.byKey(const ValueKey('nearbyMarker-$nearbyTestId')),
        );
        await tester.pump();
        expect(find.byType(MemberProfileDetails), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text('Zeit für einen Kaffee'), findsOneWidget);
        pending.completeError(const NearbyException(NearbyFailure.network));
        await tester.pumpAndSettle();
        expect(find.byType(MemberProfileDetails), findsOneWidget);
        expect(find.text('Erneut versuchen'), findsOneWidget);
        expect(api.profiles, 1);
        api.pendingProfile = () async => NearbyDetail(
          const MemberProfile(
            id: 'synthetic-nearby-profile',
            name: 'Nähe Beispiel',
            company: 'Nur im freigegebenen Profil',
            phone: '+49 30 12345678',
            availabilityStatus: 'later',
          ),
          fixtureDeadline(clock, 60),
        );
        await tester.tap(find.text('Erneut versuchen'));
        await tester.pumpAndSettle();
        expect(api.profiles, 2);
        expect(find.byType(MemberProfileDetails), findsOneWidget);
        expect(find.text('Kontaktier mich gerne später'), findsOneWidget);
        expect(find.text('Zeit für einen Kaffee'), findsNothing);
        expect(find.text('Nur im freigegebenen Profil'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('importNearbyContact')),
          findsOneWidget,
        );
        api.results = [];
        await nearby.refresh(force: true);
        await tester.pumpAndSettle();
        expect(find.text('Nur im freigegebenen Profil'), findsNothing);
        expect(find.byKey(const ValueKey('memberStatus')), findsNothing);
        await tester.ensureVisible(find.text('Schließen'));
        await tester.tap(find.text('Schließen'));
        await tester.pumpAndSettle();
        expect(nearby.selectedProfile, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'Each known status replaces the single pin silhouette without loading profiles',
      (tester) async {
        await initialise();
        for (final (status, icon) in [
          ('available', Icons.check_circle_outline),
          ('coffee', Icons.local_cafe_outlined),
          ('one_to_one', Icons.people_outline),
          ('later', Icons.schedule),
        ]) {
          final row = nearbyMember(
            now: now,
            clock: clock,
            availabilityStatus: status,
          );
          await start(tester, [row.withExpiry(row.expiry)]);
          expect(find.byIcon(icon), findsOneWidget);
          expect(find.byIcon(Icons.person), findsNothing);
          expect(api.profiles, 0);
          final layer = tester.widget<MarkerLayer>(find.byType(MarkerLayer));
          expect(
            layer.markers.single.point,
            LatLng(row.latitude, row.longitude),
          );
          expect(
            tester.getSize(find.byKey(ValueKey('nearbyMarker-${row.id}'))),
            const Size(44, 48),
          );
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'Unknown or absent status keeps a neutral pin and never invents availability',
      (tester) async {
        await initialise();
        for (final status in [null, 'future_status']) {
          await start(tester, [
            nearbyMember(now: now, clock: clock, availabilityStatus: status),
          ]);
          expect(find.byIcon(Icons.person), findsOneWidget);
          expect(find.byIcon(Icons.check_circle_outline), findsNothing);
          expect(api.profiles, 0);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets('Cluster zooms to separate pins without fetching profiles', (
      tester,
    ) async {
      await initialise();
      final map = MapController();
      await start(tester, [
        nearbyMember(
          latitude: 50.951,
          longitude: 7.121,
          id: 'a',
          clock: clock,
          now: now,
        ),
        nearbyMember(
          latitude: 50.9515,
          longitude: 7.121,
          id: 'b',
          clock: clock,
          now: now,
        ),
      ], map: map);
      await tester.tap(find.byKey(const ValueKey('nearbyCluster-a')));
      await tester.pumpAndSettle();
      expect(map.camera.zoom, greaterThan(16));
      expect(find.byKey(const ValueKey('nearbyMarker-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('nearbyMarker-b')), findsOneWidget);
      expect(api.profiles, 0);
      await tester.pumpWidget(const SizedBox());
      map.dispose();
    });
    testWidgets('240 people at one venue remain reachable in a lazy list', (
      tester,
    ) async {
      await initialise();
      await start(
        tester,
        nearbyCrowd(240, clock: clock, now: now, samePosition: true),
      );
      expect(find.text('240'), findsOneWidget);
      await tester.tap(
        find.byKey(
          const ValueKey('nearbyCluster-00000000000000000000000000000000'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nearbyMembersSheet')), findsOneWidget);
      expect(api.profiles, 0);
      expect(find.byType(ListTile).evaluate().length, lessThan(40));
      final last = find.byKey(
        const ValueKey('nearbyListMember-000000000000000000000000000000ef'),
      );
      await tester.scrollUntilVisible(
        last,
        500,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('nearbyMembersList')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Testperson 240'), findsOneWidget);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(api.profiles, 1);
      expect(find.text('Erst nach Antippen'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets(
      'Count opens distance-sorted list; expiry removes visible rows',
      (tester) async {
        await initialise();
        await start(tester, nearbyCrowd(20, clock: clock, now: now));
        await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
        await tester.pumpAndSettle();
        final first = tester.widget<ListTile>(find.byType(ListTile).first);
        final sorted = [...nearby.members]
          ..sort(
            (a, b) => a
                .distanceFrom(nearby.position!)
                .compareTo(b.distanceFrom(nearby.position!)),
          );
        expect((first.title! as Text).data, sorted.first.name);
        expect((first.subtitle! as Text).data, contains('ca.'));
        expect(api.profiles, 0);
        clock.advance(const Duration(seconds: 121));
        nearby.tick();
        await tester.pumpAndSettle();
        expect(find.byType(ListTile), findsNothing);
        expect(
          find.text(
            'Aktuell sind keine Mitglieder in diesem Umkreis verfügbar.',
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'Local devices share the list, carry channels and never create pins',
      (tester) async {
        await initialise();
        final service = MemorySearchService()
          ..accounts['1001'] = const SearchChoices(
            server: true,
            wifi: true,
            bluetooth: true,
          )
          ..state = {
            'peers': [
              {
                'id': '1234567890abcdef',
                'channels': ['wifi', 'bluetooth'],
              },
            ],
          };
        final local = MemberSearchController(service, account, nearby);
        await tester.pump();
        await local.resume();
        await start(tester, [], local: local);
        expect(find.byType(MarkerLayer), findsOneWidget);
        expect(
          tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers,
          isEmpty,
        );
        await tester.tap(find.byKey(const ValueKey('localDevices')));
        await tester.pumpAndSettle();
        expect(find.text('Noch nicht zugeordnete Geräte'), findsOneWidget);
        expect(find.text('BNI-Gerät CDEF'), findsOneWidget);
        expect(find.text('WLAN · Bluetooth'), findsOneWidget);
        service.state = {};
        await local.resume();
        await tester.pumpAndSettle();
        expect(find.text('BNI-Gerät CDEF'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        local.dispose();
      },
    );
    testWidgets('English list and singular count; logout removes members', (
      tester,
    ) async {
      await initialise();
      await start(
        tester,
        nearbyCrowd(1, clock: clock, now: now, samePosition: true),
        language: 'en',
      );
      expect(find.text('1 nearby member'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      expect(find.textContaining('approx.'), findsOneWidget);
      await account.logout();
      await tester.pumpAndSettle();
      expect(find.text('Testperson 001'), findsNothing);
      expect(
        find.text('No members are currently available in this area.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}
