import 'package:bni_app/main.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_clock.dart';
import 'package:bni_app/nearby/nearby_widgets.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/map_fixtures.dart';
import '../test/support/member_search_fixtures.dart';
import '../test/support/members_fixtures.dart';
import '../test/support/nearby_crowd_fixtures.dart';
import '../test/support/nearby_fixtures.dart';
import '../test/support/settings_fixtures.dart';

class _NoUpdates implements AppUpdateService {
  @override
  Future<AvailableUpdate?> check({bool force = false}) async => null;
  @override
  Future<void> dismiss(AvailableUpdate update) async {}
  @override
  Future<bool> open(AvailableUpdate update) async => false;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android: 240 synthetic map members, zoom, full list and crowded venue',
    (tester) async {
      var surfaceConverted = false;
      final screenshots = <String>[];
      Future<void> screenshot(String name) async {
        if (!surfaceConverted) {
          await binding.convertFlutterSurfaceToImage();
          surfaceConverted = true;
        }
        await tester.pumpAndSettle();
        await binding.takeScreenshot(name);
        screenshots.add(name);
      }

      for (final samePosition in [false, true]) {
        final now = DateTime.now().toUtc();
        final store = MemoryMemberStore();
        final account = MembersController(FixtureProfiles(), store: store);
        await account.login('synthetic', 'synthetic', loadMembers: false);
        account.dispose();
        final api = FixtureNearbyApi()
          ..results = nearbyCrowd(
            240,
            clock: NearbyClock.system,
            now: now,
            samePosition: samePosition,
          );
        final location = FixtureLocation()..status = LocationAccess.granted;
        final search = MemorySearchService()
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
        await tester.pumpWidget(
          BniApp(
            key: UniqueKey(),
            initialLocale: const Locale('de'),
            updateService: _NoUpdates(),
            settings: MemorySettings(),
            profileApi: FixtureProfiles(),
            memberStore: store,
            nearbyApi: api,
            memberSearchService: search,
            locationService: location,
            chapterSource: FixtureChapters(),
          ),
        );
        await tester.pumpAndSettle();
        location.controller.add(
          DevicePosition(
            latitude: 50.95,
            longitude: 7.12,
            accuracy: 10,
            timestamp: now,
          ),
        );
        await tester.pumpAndSettle();
        final nearby = tester
            .widget<NearbyMarkers>(find.byType(NearbyMarkers))
            .controller;
        expect(nearby.members, hasLength(240));
        expect(api.profiles, 0);
        final map = tester
            .widget<FlutterMap>(find.byType(FlutterMap))
            .mapController!;
        map.move(const LatLng(50.951, 7.121), samePosition ? 16 : 14);
        await tester.pumpAndSettle();
        if (!samePosition) {
          await screenshot('android-240-overview-DE');
          final before = map.camera.zoom;
          final cluster = find.byWidgetPredicate(
            (w) =>
                w is InkResponse &&
                (w.key as ValueKey?)?.value.toString().startsWith(
                      'nearbyCluster-',
                    ) ==
                    true,
          );
          expect(cluster, findsWidgets);
          await tester.tap(cluster.first);
          await tester.pumpAndSettle();
          expect(map.camera.zoom, greaterThan(before));
          expect(api.profiles, 0);
          await screenshot('android-240-expanded-DE');
          await tester.ensureVisible(
            find.byKey(const ValueKey('nearbyMembers')),
          );
          await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
        } else {
          await screenshot('android-240-same-venue-DE');
          await tester.tap(
            find.byKey(
              const ValueKey('nearbyCluster-00000000000000000000000000000000'),
            ),
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('nearbyMembersSheet')),
          findsOneWidget,
        );
        expect(api.profiles, 0);
        await screenshot(
          samePosition ? 'android-240-venue-list-DE' : 'android-240-list-DE',
        );
        final list = find.descendant(
          of: find.byKey(const ValueKey('nearbyMembersList')),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.byKey(
            ValueKey(
              samePosition
                  ? 'nearbyListMember-000000000000000000000000000000ef'
                  : 'nearbyLocalPeer-1234567890abcdef',
            ),
          ),
          600,
          scrollable: list,
          maxScrolls: 60,
        );
        expect(
          find.text(samePosition ? 'Testperson 240' : 'WLAN · Bluetooth'),
          findsOneWidget,
        );
        expect(api.profiles, 0);
        await screenshot(
          samePosition
              ? 'android-240-venue-last-member-DE'
              : 'android-240-local-devices-DE',
        );
        await tester.tap(find.text('Schließen'));
        await tester.pumpAndSettle();
        if (!samePosition) {
          await tester.tap(find.text('EN'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
          await tester.pumpAndSettle();
          expect(find.text('240 nearby members'), findsWidgets);
          await screenshot('android-240-list-EN');
          await tester.tap(find.byType(ListTile).first);
          await tester.pumpAndSettle();
          expect(api.profiles, 1);
          expect(find.text('Erst nach Antippen'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await location.controller.close();
      }
      binding.reportData ??= {};
      binding.reportData!['nearbyPresentation'] = {
        'status': 'PASS',
        'syntheticMembers': 240,
        'backendRequests': 0,
        'productionUsersCreated': 0,
        'distributedAndSameVenue': true,
        'localDevicesInSameList': true,
        'profilesOnlyOnSelection': true,
        'germanAndEnglish': true,
        'screenshots': screenshots,
      };
    },
  );
}
