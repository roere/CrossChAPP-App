import 'package:bni_app/privacy/privacy_service.dart';
import 'package:bni_app/main.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/map/location_map.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/nearby/nearby_clock.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';
import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

void main() {
  for (final accuracy in [10.0, 99.0]) {
    testWidgets(
      'Person pin at zero distance remains visible and clickable with accuracy $accuracy',
      (tester) async {
        final store = MemoryMemberStore();
        final bootstrap = MembersController(FixtureProfiles(), store: store);
        await bootstrap.login('synthetic', 'synthetic', loadMembers: false);
        bootstrap.dispose();
        final location = FixtureLocation()..status = LocationAccess.granted;
        final service = MemorySearchService()
          ..accounts['1001'] = const SearchChoices(bluetooth: true);
        final api = FixtureNearbyApi();
        await tester.pumpWidget(
          BniApp(
            initialLocale: const Locale('de'),
            profileApi: FixtureProfiles(),
            privacyService: MemoryPrivacyService(),
            memberStore: store,
            locationService: location,
            mapTileProvider: FixtureTiles(),
            memberSearchService: service,
            nearbyApi: api,
            chapters: const [
              ChapterMeeting(
                id: '67890',
                name: 'BNI Alpha (Musterstadt)',
                location: MeetingLocation(latitude: 51.1, longitude: 7.3),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        location.controller.add(
          DevicePosition(
            latitude: 50.95,
            longitude: 7.12,
            accuracy: accuracy,
            timestamp: DateTime.now(),
          ),
        );
        await tester.pumpAndSettle();
        final gps = tester.getRect(
          find.byKey(const ValueKey('currentPosition')),
        );
        final id = List.filled(64, 'a').join();
        service.state = {
          'peers': [
            {
              'id': '8000000000000001',
              'peerId': id,
              'name': 'Alex Beispiel',
              'memberId': 'synthetic-member',
              'chapterId': '67890',
              'chapterName': 'BNI Alpha (Musterstadt)',
              'latitude': 50.95,
              'longitude': 7.12,
              'accuracy': accuracy,
              'availabilityStatus': 'available',
              'observedAt': DateTime.now().toUtc().toIso8601String(),
              'expiresNanos': NearbyClock.system.nowNanos! + 50000000000,
              'channels': ['bluetooth'],
              'status': {'bluetooth': 'authenticated'},
            },
          ],
        };
        await tester
            .widget<LocationMap>(find.byType(LocationMap))
            .memberSearch!
            .resume();
        await tester.pumpAndSettle();
        final first = find.byKey(ValueKey(('personFirstName', 'local-$id')));
        final chapter = find.byKey(ValueKey(('personChapter', 'local-$id')));
        final marker = find.byKey(ValueKey('nearbyMarker-local-$id'));
        expect(marker, findsOneWidget);
        expect(
          find.descendant(
            of: marker,
            matching: find.byIcon(Icons.check_circle_outline),
          ),
          findsOneWidget,
        );
        expect(tester.widget<Text>(first).data, 'Alex');
        expect(tester.widget<Text>(chapter).data, 'Alpha (Musterstadt)');
        expect(
          tester.getRect(find.byKey(const ValueKey('currentPosition'))),
          gps,
        );
        expect(tester.getRect(chapter).overlaps(gps), isTrue);
        expect(api.profiles, 0);
        final nearby = tester
            .widget<LocationMap>(find.byType(LocationMap))
            .nearby!;
        nearby.localProfileLoader = (_) async => MemberProfile(
          id: 'local-$id',
          name: 'Alex Beispiel',
          availabilityStatus: 'available',
        );
        await tester.tap(find.byKey(ValueKey('nearbyMarker-local-$id')));
        await tester.pumpAndSettle();
        expect(nearby.selectedProfile?.name, 'Alex Beispiel');
        final selected = nearby.selectedProfile;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pumpAndSettle();
        expect(nearby.selectedProfile, same(selected));
        expect(find.text('Alex Beispiel'), findsOneWidget);
        expect(
          find.textContaining('Dieses Profil ist nicht mehr'),
          findsNothing,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(nearby.selectedProfile, same(selected));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(
          nearby.selectedProfile,
          isNull,
          reason: 'A genuinely hidden app retains the private-data lifecycle',
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(nearby.selectedProfile?.name, 'Alex Beispiel');
        expect(
          find.textContaining('Dieses Profil ist nicht mehr'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await location.controller.close();
      },
    );
  }
}
