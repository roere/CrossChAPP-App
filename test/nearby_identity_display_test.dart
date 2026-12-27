import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/nearby/contact_import_button.dart';
import 'package:bni_app/nearby/nearby_widgets.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

void main() {
  late FakeNearbyClock clock;
  late MembersController account;
  late NearbyController nearby;
  late MemorySearchService service;
  late MemberSearchController search;
  late DateTime now;
  final identity = List.filled(64, 'a').join();

  Map<Object?, Object?> peer({
    String alias = '8000000000000001',
    String channel = 'bluetooth',
    String? canonical,
    bool positioned = true,
  }) => {
    'id': alias,
    'peerId': canonical ?? identity,
    'name': 'Erkannte Person',
    'memberId': 'canonical-member',
    'chapterId': '67890',
    'chapterName': 'Testchapter',
    'channels': [channel],
    'status': {channel: 'authenticated'},
    if (positioned) ...{
      'latitude': 50.95,
      'longitude': 7.12,
      'accuracy': 20,
      'observedAt': now.toIso8601String(),
      'expiresNanos': clock.value! + 50000000000,
    },
  };

  Future<void> start(
    WidgetTester tester,
    List<Map<Object?, Object?>> peers, {
    String language = 'de',
  }) async {
    clock = FakeNearbyClock();
    now = DateTime.now().toUtc();
    account = MembersController(FixtureProfiles());
    await account.login('synthetic', 'synthetic', loadMembers: false);
    nearby = NearbyController(
      FixtureNearbyApi(clock: clock),
      account,
      clock: () => now,
      monotonicClock: clock,
      startTimer: false,
      enabled: false,
    );
    nearby.updatePosition(
      DevicePosition(
        latitude: 50.95,
        longitude: 7.12,
        accuracy: 10,
        timestamp: now,
      ),
    );
    service = MemorySearchService()
      ..accounts[account.session!.accountId] = const SearchChoices(
        bluetooth: true,
        aware: true,
      );
    search = MemberSearchController(service, account, nearby);
    addTearDown(search.dispose);
    await tester.pump();
    // Build fixtures only after clocks are initialized.
    service.state = {'peers': peers};
    await search.resume();
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: NearbyControls(
            controller: nearby,
            localSearch: search,
            onRequestLocation: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> update(
    WidgetTester tester,
    List<Map<Object?, Object?>> peers,
  ) async {
    service.state = {'peers': peers};
    await search.resume();
    await tester.pumpAndSettle();
  }

  tearDown(() {
    nearby.dispose();
    account.dispose();
  });

  testWidgets(
    'One positioned person across BLE and Aware has no device counter or duplicate row',
    (tester) async {
      await start(tester, []);
      await update(tester, [
        peer(),
        peer(alias: '8000000000000002', channel: 'aware'),
      ]);
      expect(find.text('1 Mitglied in der Nähe'), findsOneWidget);
      expect(find.byKey(const ValueKey('localDevices')), findsNothing);
      expect(nearby.members, hasLength(1));
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      expect(find.text('Erkannte Person'), findsOneWidget);
      expect(find.byType(ListTile), findsOneWidget);
      expect(find.text('Noch nicht zugeordnete Geräte'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Only fresh authenticated local fixes supply the marker status, and absent values clear it',
    (tester) async {
      await start(tester, []);
      await update(tester, [
        {...peer(), 'availabilityStatus': 'coffee'},
      ]);
      expect(nearby.members.single.availabilityStatus, 'coffee');
      await update(tester, [peer()]);
      expect(nearby.members.single.availabilityStatus, isNull);
      await update(tester, [
        {
          ...peer(),
          'availabilityStatus': 'later',
          'status': {'bluetooth': 'discovered'},
        },
      ]);
      expect(nearby.members, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Additional unknown aliases remain devices until authenticated and disappear on expiry',
    (tester) async {
      await start(tester, []);
      final unknown = <Object?, Object?>{
        'id': '800000000000bdb3',
        'name': 'Erkannte Person', // A name alone is no identity proof.
        'channels': ['aware'],
        'status': {'aware': 'discovered'},
      };
      await update(tester, [peer(), unknown]);
      expect(find.text('1 Mitglied in der Nähe'), findsOneWidget);
      expect(find.text('1 noch nicht zugeordnetes Gerät'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('localDevices')));
      await tester.pumpAndSettle();
      expect(find.text('Erkannte Person'), findsOneWidget);
      expect(find.text('BNI-Gerät BDB3'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(
              find.byKey(const ValueKey('nearbyLocalPeer-800000000000bdb3')),
            )
            .onTap,
        isNull,
      );
      await update(tester, [peer()]);
      expect(find.text('BNI-Gerät BDB3'), findsNothing);
      expect(find.text('Noch nicht zugeordnete Geräte'), findsNothing);
      expect(find.byKey(const ValueKey('localDevices')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'A person survives lost coordinates once, without a pin or device count, and returns to positioned list',
    (tester) async {
      await start(tester, []);
      await update(tester, [
        peer(),
        peer(alias: '8000000000000002', channel: 'aware'),
      ]);
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      await update(tester, [
        peer(positioned: false),
        peer(alias: '8000000000000002', channel: 'aware', positioned: false),
      ]);
      expect(nearby.members, isEmpty);
      expect(find.text('1 Mitglied in der Nähe'), findsNWidgets(2));
      expect(find.text('Erkannte Person'), findsOneWidget);
      expect(find.textContaining('Standort nicht verfügbar'), findsOneWidget);
      expect(
        find.textContaining('Bluetooth · Wi-Fi Aware (NAN)'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('localDevices')), findsNothing);
      final row = tester.widget<ListTile>(
        find.byKey(ValueKey('nearbyUnpositionedMember-$identity')),
      );
      expect(row.onTap, isNotNull);
      await update(tester, [peer()]);
      expect(find.textContaining('Standort nicht verfügbar'), findsNothing);
      expect(find.text('Erkannte Person'), findsOneWidget);
      expect(nearby.members, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Two same-name identities stay separate while a disconnected alias adds no duplicate',
    (tester) async {
      await start(tester, []);
      final old = peer(alias: '8000000000000003', positioned: false)
        ..['status'] = {'bluetooth': 'transport_disconnected'};
      await update(tester, [
        peer(),
        peer(
          alias: '8000000000000002',
          canonical: List.filled(64, 'b').join(),
          positioned: false,
        ),
        old,
      ]);
      expect(find.text('2 Mitglieder in der Nähe'), findsOneWidget);
      expect(find.byKey(const ValueKey('localDevices')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      expect(find.text('Erkannte Person'), findsNWidgets(2));
      expect(find.byType(ListTile), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Authentication on a disabled channel cannot identify an unknown active-channel device',
    (tester) async {
      await start(tester, []);
      final raw = peer(channel: 'aware', positioned: false)
        ..['channels'] = ['aware', 'wifi']
        ..['status'] = {'aware': 'discovered', 'wifi': 'authenticated'};
      await update(tester, [raw]);
      expect(find.text('0 Mitglieder in der Nähe'), findsOneWidget);
      expect(find.text('1 noch nicht zugeordnetes Gerät'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('localDevices')));
      await tester.pumpAndSettle();
      expect(find.text('Erkannte Person'), findsNothing);
      expect(find.text('BNI-Gerät 0001'), findsOneWidget);
      expect(find.textContaining('Standort nicht verfügbar'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Unpositioned profiles are fetched only after selecting the person',
    (tester) async {
      await start(tester, []);
      var requests = 0, photos = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AndroidMemberSearch.channel,
        (call) async {
          if (call.method == 'photo') {
            photos++;
            return <String, Object?>{
              'url': 'https://example.org/redundant.png',
              'bytes': base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              ),
            };
          }
          expect(call.method, 'profileDetails');
          expect(call.arguments, {'peerId': identity});
          requests++;
          return {
            'card': const LocalCard(
              name: 'Erkannte Person',
              chapter: 'Testchapter',
              company: 'Erst nach Auswahl',
            ).encode(),
            'availabilityStatus': 'coffee',
          };
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          AndroidMemberSearch.channel,
          null,
        ),
      );
      await update(tester, [peer(positioned: false)]);
      expect(requests, 0);
      expect(photos, 0);
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      expect(requests, 0);
      expect(photos, 0);
      await tester.tap(
        find.byKey(ValueKey('nearbyUnpositionedMember-$identity')),
      );
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(photos, 1);
      expect(find.text('Erst nach Auswahl'), findsOneWidget);
      expect(find.text('Zeit für einen Kaffee'), findsOneWidget);
      expect(find.byIcon(Icons.local_cafe_outlined), findsOneWidget);
      expect(find.byKey(const ValueKey('importNearbyContact')), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(nearby.members, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Positioned nearby profile offers explicit contact import after selection',
    (tester) async {
      await start(tester, []);
      nearby.localProfileLoader = search.loadPeerProfile;
      var exports = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AndroidMemberSearch.channel,
        (call) async {
          if (call.method == 'photo') return <String, Object?>{};
          return {
            'card': const LocalCard(
              name: 'Erkannte Person',
              chapter: 'Testchapter',
              phone: '+49 123',
              email: 'released@example.org',
            ).encode(),
            'availabilityStatus': null,
          };
        },
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        ContactImportButton.channel,
        (call) async {
          exports++;
          expect((call.arguments as Map)['name'], 'Erkannte Person');
          expect((call.arguments as Map)['email'], 'released@example.org');
          return true;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          AndroidMemberSearch.channel,
          null,
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          ContactImportButton.channel,
          null,
        );
      });
      await update(tester, [peer()]);
      expect(find.byKey(const ValueKey('importNearbyContact')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Erkannte Person'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('importNearbyContact'));
      expect(button, findsOneWidget);
      expect(exports, 0);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(exports, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Last local profile failure survives closing and contains no contact values',
    (tester) async {
      await start(tester, []);
      await update(tester, [peer()]);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AndroidMemberSearch.channel,
        (call) async => {'card': 'invalid PRIVATE CONTACT VALUE'},
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          AndroidMemberSearch.channel,
          null,
        ),
      );
      await expectLater(
        search.loadPeerProfile(identity),
        throwsFormatException,
      );
      nearby.clearSelection();
      expect(search.profileReadDiagnostics, {
        'lastProfileStage': 'contact_card',
        'lastProfileOutcome': 'invalid_data',
      });
      expect(
        jsonEncode(search.profileReadDiagnostics),
        isNot(contains('PRIVATE')),
      );
      await account.logout();
      expect(search.profileReadDiagnostics.values, everyElement(isNull));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Malformed optional public URLs keep the received profile and photo usable',
    (tester) async {
      await start(tester, []);
      await update(tester, [peer()]);
      final photo = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AndroidMemberSearch.channel,
        (call) async {
          if (call.method == 'photo') return {'bytes': photo};
          return {
            'card': const LocalCard(
              name: 'Test Person',
              chapter: 'Test Chapter',
            ).encode(),
            'fields': jsonEncode({
              'id': identity,
              'full_name': 'Test Person',
              'company': 'Test Company',
              'email': 'released@example.org',
              'website_url': 'https://example.org/a?value=%25',
              'profile_url': 'https://example.org/a?value=%FF',
            }),
          };
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          AndroidMemberSearch.channel,
          null,
        ),
      );
      final profile = await search.loadPeerProfile(identity);
      expect(profile.name, 'Test Person');
      expect(profile.company, 'Test Company');
      expect(profile.email, 'released@example.org');
      expect(profile.photoBytes, photo);
      expect(profile.website, isNull);
      expect(profile.profileUrl, isNull);
      expect(search.profileReadDiagnostics['lastProfileOutcome'], 'loaded');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Successful profile read replaces the retained failure category',
    (tester) async {
      await start(tester, []);
      await update(tester, [peer()]);
      var valid = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        AndroidMemberSearch.channel,
        (call) async {
          if (call.method == 'photo') return <String, Object?>{};
          return {
            'card': valid
                ? const LocalCard(
                    name: 'Test Person',
                    chapter: 'Test Chapter',
                  ).encode()
                : 'invalid',
          };
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          AndroidMemberSearch.channel,
          null,
        ),
      );
      await expectLater(
        search.loadPeerProfile(identity),
        throwsFormatException,
      );
      valid = true;
      await search.loadPeerProfile(identity);
      expect(search.profileReadDiagnostics, {
        'lastProfileStage': 'public_projection',
        'lastProfileOutcome': 'loaded',
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'English singular and plural labels, unpositioned identity and logout stay consistent',
    (tester) async {
      await start(tester, [], language: 'en');
      Map<Object?, Object?> unknown(String id) => {
        'id': id,
        'channels': ['bluetooth'],
      };
      await update(tester, [
        peer(positioned: false),
        unknown('8000000000000002'),
      ]);
      expect(find.text('1 nearby member'), findsOneWidget);
      expect(find.text('1 unidentified device'), findsOneWidget);
      await update(tester, [
        peer(positioned: false),
        unknown('8000000000000002'),
        unknown('8000000000000003'),
      ]);
      expect(find.text('2 unidentified devices'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nearbyMembers')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Location unavailable'), findsOneWidget);
      await account.logout();
      await tester.pumpAndSettle();
      expect(find.text('Erkannte Person'), findsNothing);
      expect(find.textContaining('BNI device'), findsNothing);
      expect(find.byKey(const ValueKey('localDevices')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
