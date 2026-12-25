import 'dart:async';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/location_map.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/settings/member_search_permissions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';
import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

class PermissionSearchService extends MemorySearchService
    implements SearchPermissionService {
  final requests = <bool>[];
  int settingsOpened = 0;
  bool completed = true;
  Completer<SearchChoices>? delayedLoad;
  @override
  Future<SearchChoices> load(String accountId) =>
      delayedLoad?.future ?? super.load(accountId);
  @override
  Future<bool> requestPermissions(
    String accountId, {
    required bool automatic,
  }) async {
    requests.add(automatic);
    return completed;
  }

  @override
  Future<bool> openAppSettings() async {
    settingsOpened++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Android adapter carries automatic versus explicit intent and deferral',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AndroidMemberSearch.channel, (call) async {
            calls.add(call);
            if (call.method == 'openAppSettings') return true;
            return {'deferred': call.arguments['automatic'] == true};
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(AndroidMemberSearch.channel, null),
      );
      final service = AndroidMemberSearch();
      expect(
        await service.requestPermissions('1001', automatic: true),
        isFalse,
      );
      expect(
        await service.requestPermissions('1001', automatic: false),
        isTrue,
      );
      expect(await service.openAppSettings(), isTrue);
      expect(calls.map((c) => c.method), [
        'requestPermissions',
        'requestPermissions',
        'openAppSettings',
      ]);
      expect(calls.first.arguments, {'accountId': '1001', 'automatic': true});
    },
  );

  testWidgets(
    'Only a visible map prompts; polling and later resumes do not repeat it',
    (tester) async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        accounts,
        startTimer: false,
        enabled: false,
      );
      final service = PermissionSearchService()
        ..delayedLoad = Completer<SearchChoices>();
      final search = MemberSearchController(service, accounts, nearby);
      final location = FixtureLocation();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: LocationMap(
              location: location,
              tileProvider: FixtureTiles(),
              nearby: nearby,
              memberSearch: search,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final navigator = Navigator.of(tester.element(find.byType(LocationMap)));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Another route')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      service.delayedLoad!.complete(const SearchChoices(bluetooth: true));
      await tester.pumpAndSettle();
      await search.resume();
      await tester.pumpAndSettle();
      expect(service.requests, isEmpty);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(service.requests, [true]);
      for (var i = 0; i < 3; i++) {
        await search.resume();
        await search.mapOpened();
        await tester.pumpAndSettle();
      }
      expect(service.requests, [true]);
      await search.requestPermissions();
      expect(service.requests, [true, false]);
      expect(service.saves, 0);
      expect(search.choices.bluetooth, isTrue);
      await tester.pumpWidget(const SizedBox());
      search.dispose();
      nearby.dispose();
      accounts.dispose();
      await location.controller.close();
    },
  );

  testWidgets(
    'Deferred automatic requests do not create an immediate dialog retry loop',
    (tester) async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        accounts,
        startTimer: false,
        enabled: false,
      );
      final service = PermissionSearchService()
        ..completed = false
        ..accounts['1001'] = const SearchChoices(bluetooth: true);
      final search = MemberSearchController(service, accounts, nearby);
      await tester.pump();
      await tester.pump();
      await search.mapOpened();
      for (var i = 0; i < 10; i++) {
        await search.mapOpened();
      }
      expect(service.requests, [true]);
      search.dispose();
      nearby.dispose();
      accounts.dispose();
    },
  );

  testWidgets(
    'Blocked rights show a settings action without automatic requests',
    (tester) async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        accounts,
        startTimer: false,
        enabled: false,
      );
      final service = PermissionSearchService()
        ..accounts['1001'] = const SearchChoices(bluetooth: true)
        ..state['permissions'] = {
          'supported': true,
          'missing': ['android.permission.BLUETOOTH_SCAN'],
          'requestable': false,
          'settingsRequired': true,
        };
      final search = MemberSearchController(service, accounts, nearby);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: MemberSearchPermissionNotice(search: search)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Systemberechtigung fehlt'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('requestMemberSearchPermissions')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('memberSearchPermissionSettings')),
      );
      await tester.pumpAndSettle();
      expect(service.settingsOpened, 1);
      expect(service.requests, isEmpty);
      service.state['permissions'] = {'supported': true, 'missing': []};
      await search.resume();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('memberSearchPermissionNotice')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      search.dispose();
      nearby.dispose();
      accounts.dispose();
    },
  );
}
