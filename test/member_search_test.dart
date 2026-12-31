import 'package:bni_app/privacy/privacy_service.dart';
import 'package:bni_app/privacy/privacy_notice.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/main.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/nearby/nearby_api.dart';
import 'package:bni_app/settings/admin_page.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';
import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';
import 'support/settings_fixtures.dart';

Future<void> settleSearch() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

DevicePosition fix(DateTime now) => DevicePosition(
  latitude: 50.95,
  longitude: 7.12,
  accuracy: 10,
  timestamp: now,
);

class SwitchingAccounts extends FixtureProfiles {
  bool second = false;
  @override
  Future<AppBaseSession> login(String identifier, String password) async =>
      AppBaseSession(
        second ? '1' * 64 : testSessionToken,
        'Testkonto',
        accountId: second ? '1002' : '1001',
      );
}

void main() {
  test(
    'Missing beta choice uses current default and saved choices round trip',
    () {
      final legacy = SearchChoices.fromMap({
        'server': true,
        'wifi': true,
        'bluetooth': true,
      });
      expect(legacy.strategy, 'parallel');
      expect(legacy.available, isTrue);
      expect(const SearchChoices().betaTest, isFalse);
      expect(legacy.betaTest, isFalse);
      expect(SearchChoices.fromMap({'betaTest': false}).betaTest, isFalse);
      expect(
        legacy.lan || legacy.aware || legacy.mesh || legacy.google,
        isFalse,
      );
      final all = legacy.copyWith(
        wifi: false,
        lan: true,
        aware: true,
        mesh: true,
        google: true,
        notifications: true,
        betaTest: true,
        betaConsentVersion: PrivacyNotice.policyId,
        strategy: 'automatic',
      );
      expect(SearchChoices.fromMap(all.toMap()).toMap(), all.toMap());
      expect(all.copyWith(server: false).lan, isTrue);
      expect(SearchChoices.fromMap({'betaTest': 'true'}).betaTest, isFalse);
      expect(all.copyWith(available: false).any, isFalse);
      expect(
        SearchChoices.fromMap({'bluetooth': true, 'available': 'true'}).any,
        isFalse,
      );
    },
  );

  test(
    'Stored Aware and Direct conflict keeps Aware and all other choices',
    () {
      for (final strategy in ['automatic', 'parallel']) {
        final saved = SearchChoices(
          server: true,
          wifi: true,
          bluetooth: true,
          lan: true,
          aware: true,
          mesh: true,
          google: true,
          strategy: strategy,
        );
        expect(
          SearchChoices.fromMap(saved.toMap()).toMap(),
          saved.copyWith(wifi: false).toMap(),
        );
      }
      final directOnly = const SearchChoices(wifi: true);
      expect(
        SearchChoices.fromMap(directOnly.toMap()).toMap(),
        directOnly.toMap(),
      );
      expect(SearchChoices.fromMap(const SearchChoices().toMap()).any, isFalse);
    },
  );

  test(
    'Automatic search recovers from network failure with a bounded retry delay',
    () async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final clock = FakeNearbyClock();
      var now = DateTime.now();
      final api = FixtureNearbyApi(clock: clock)
        ..failure = NearbyFailure.network;
      final nearby = NearbyController(
        api,
        accounts,
        monotonicClock: clock,
        clock: () => now,
        startTimer: false,
        enabled: false,
      );
      nearby.configureAutomatic(true, accountId: '1001');
      nearby.updatePosition(fix(now));
      await settleSearch();
      expect(api.controls, 1);
      api.failure = null;
      for (var i = 0; i < 29; i++) {
        clock.advance(const Duration(seconds: 1));
        nearby.tick();
      }
      await settleSearch();
      expect(api.controls, 1);
      clock.advance(const Duration(seconds: 2));
      now = now.add(const Duration(seconds: 31));
      nearby.updatePosition(fix(now));
      nearby.tick();
      await settleSearch();
      expect(api.publications, 1);
      nearby.dispose();
      accounts.dispose();
    },
  );
  test(
    'Account switch never inherits another account channels or late status',
    () async {
      final api = SwitchingAccounts();
      final accounts = MembersController(api);
      await accounts.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        accounts,
        startTimer: false,
        enabled: false,
      );
      final service = MemorySearchService()
        ..accounts['1001'] = const SearchChoices(
          server: true,
          wifi: true,
          betaTest: true,
        )
        ..accounts['1002'] = const SearchChoices(
          bluetooth: true,
          betaTest: false,
        );
      final search = MemberSearchController(service, accounts, nearby);
      await settleSearch();
      expect(search.choices.wifi, isTrue);
      await accounts.logout();
      api.second = true;
      await accounts.login('b', 'p', loadMembers: false);
      await settleSearch();
      expect(search.accountId, '1002');
      expect(search.choices.bluetooth, isTrue);
      expect(search.choices.server, isFalse);
      expect(search.choices.betaTest, isFalse);
      expect(search.choices.wifi, isFalse);
      expect(service.accounts['1001']!.server, isTrue);
      search.dispose();
      nearby.dispose();
      accounts.dispose();
    },
  );
  test('Stored intent starts automatically, survives interruption and restores on reopen', () async {
    final accounts = MembersController(FixtureProfiles());
    await accounts.login('a', 'p', loadMembers: false);
    final clock = FakeNearbyClock(), now = DateTime.now();
    final api = FixtureNearbyApi(clock: clock);
    final nearby = NearbyController(
      api,
      accounts,
      monotonicClock: clock,
      clock: () => now,
      startTimer: false,
      enabled: false,
    );
    final service = MemorySearchService()
      ..accounts['1001'] = const SearchChoices(
        server: true,
        wifi: true,
        bluetooth: true,
      );
    var search = MemberSearchController(service, accounts, nearby);
    await settleSearch();
    nearby.updatePosition(fix(now));
    await settleSearch();
    await nearby.refresh();
    expect(api.publications, 1);
    expect(api.searches, 1);
    expect(api.activations, [true]);
    service.unavailable = true;
    await search.resume();
    expect(search.failed, isTrue);
    expect(search.choices.server, isTrue);
    expect(search.choices.wifi, isTrue);
    expect(search.choices.bluetooth, isTrue);
    search.dispose();
    service.unavailable = false;
    search = MemberSearchController(service, accounts, nearby);
    await settleSearch();
    expect(search.choices.server, isTrue);
    expect(search.choices.wifi, isTrue);
    expect(search.choices.bluetooth, isTrue);
    expect(
      service.saves,
      0,
      reason: 'Opening never rewrites saved choices or requests activation',
    );
    search.dispose();
    nearby.dispose();
    accounts.dispose();
    await settleSearch();
  });

  test('Unchecked server channel sends no GPS search and starts after explicit save', () async {
    final accounts = MembersController(FixtureProfiles());
    await accounts.login('a', 'p', loadMembers: false);
    final api = FixtureNearbyApi(), now = DateTime.now();
    final nearby = NearbyController(
      api,
      accounts,
      clock: () => now,
      startTimer: false,
      enabled: false,
    );
    final service = MemorySearchService()
      ..accounts['1001'] = const SearchChoices(bluetooth: true);
    final search = MemberSearchController(service, accounts, nearby);
    await settleSearch();
    nearby.updatePosition(fix(now));
    await nearby.refresh(force: true);
    expect(api.searches, 0);
    expect(api.publications, 0);
    await search.save(const SearchChoices(server: true, bluetooth: true));
    await settleSearch();
    expect(api.publications, 1);
    await search.save(const SearchChoices(bluetooth: true));
    await settleSearch();
    expect(api.hides, 1);
    expect(search.choices.server, isFalse);
    search.dispose();
    nearby.dispose();
    accounts.dispose();
    await settleSearch();
  });

  test(
    'Foreground/background handoff preserves lease and adopts native renewal',
    () async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final clock = FakeNearbyClock();
      var now = DateTime.now();
      final api = FixtureNearbyApi(clock: clock);
      final nearby = NearbyController(
        api,
        accounts,
        monotonicClock: clock,
        clock: () => now,
        startTimer: false,
        enabled: false,
      );
      nearby.configureAutomatic(true, accountId: '1001');
      nearby.updatePosition(fix(now));
      await settleSearch();
      await nearby.refresh();
      nearby.setForeground(false);
      await settleSearch();
      expect(api.hides, 0);
      clock.advance(const Duration(seconds: 31));
      now = now.add(const Duration(seconds: 31));
      nearby.setForeground(true);
      nearby.updatePosition(fix(now));
      await settleSearch();
      await nearby.refresh();
      expect(api.hides, 0);
      expect(api.activations, [true, false]);
      nearby.configureAutomatic(false, accountId: '1001');
      await settleSearch();
      expect(api.hides, 1);
      nearby.dispose();
      accounts.dispose();
    },
  );

  test('Logout hides choices and peers, re-login restores only this account intent', () async {
    final accounts = MembersController(FixtureProfiles());
    await accounts.login('a', 'p', loadMembers: false);
    final nearby = NearbyController(
      FixtureNearbyApi(),
      accounts,
      startTimer: false,
      enabled: false,
    );
    final service = MemorySearchService()
      ..accounts['1001'] = const SearchChoices(wifi: true);
    final search = MemberSearchController(service, accounts, nearby);
    await settleSearch();
    expect(search.choices.wifi, isTrue);
    await accounts.logout();
    await settleSearch();
    expect(search.authenticated, isFalse);
    expect(search.choices.any, isFalse);
    await accounts.login('a', 'p', loadMembers: false);
    await settleSearch();
    expect(search.choices.wifi, isTrue);
    expect(service.saves, 0);
    search.dispose();
    nearby.dispose();
    accounts.dispose();
  });

  testWidgets(
    'Signed admin has exact order, saves preferences and retains draft during polling',
    (tester) async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        accounts,
        startTimer: false,
        enabled: false,
      );
      final service = MemorySearchService()
        ..accounts['1001'] = const SearchChoices(
          server: true,
          wifi: true,
          bluetooth: true,
          available: false,
          betaTest: false,
        );
      final search = MemberSearchController(service, accounts, nearby);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: AdminPage(
            settings: MemorySettings(),
            updates: AndroidAppUpdates(),
            memberSearch: search,
            privacyService: MemoryPrivacyService()
              ..notices['1001'] = PrivacyNotice.localized(
                AppLocalizations(const Locale('de')),
              ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final keys = [
        'saveSettings',
        'memberSearchTitle',
        'memberSearchBluetooth',
        'memberSearchAware',
        'memberSearchLan',
        'memberSearchMesh',
        'memberSearchGoogle',
        'memberSearchServer',
        'memberSearchWifi',
        'memberSearchAutomatic',
        'memberSearchParallel',
        'memberSearchNotifications',
        'memberSearchBetaTest',
        'saveMemberSearch',
        'installedVersion',
      ];
      for (var i = 0; i < keys.length - 1; i++) {
        expect(
          tester.getTopLeft(find.byKey(ValueKey(keys[i]))).dy,
          lessThan(tester.getTopLeft(find.byKey(ValueKey(keys[i + 1]))).dy),
        );
      }
      expect(find.text('Standort sichtbar machen'), findsNothing);
      expect(find.byKey(const ValueKey('memberSearchAvailable')), findsNothing);
      expect(find.byKey(const ValueKey('memberSearchWifi')), findsOneWidget);
      expect(find.text('Aktiv'), findsNothing);
      expect(find.text('Aus'), findsNothing);
      for (final tile in tester.widgetList<CheckboxListTile>(
        find.byType(CheckboxListTile),
      )) {
        expect(tile.subtitle, isNull);
        expect(
          tile.value,
          isFalse,
          reason: 'Previously unavailable stays visibly off',
        );
      }
      await tester.ensureVisible(find.byKey(const ValueKey('memberSearchLan')));
      await tester.tap(find.byKey(const ValueKey('memberSearchLan')));
      await search.resume();
      await tester.pump();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('memberSearchLan')),
            )
            .value,
        isTrue,
      );
      expect(service.saves, 0);
      await tester.ensureVisible(
        find.byKey(const ValueKey('memberSearchBetaTest')),
      );
      await tester.tap(find.byKey(const ValueKey('memberSearchBetaTest')));
      await search.resume();
      await tester.pump();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('memberSearchBetaTest')),
            )
            .value,
        isTrue,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('memberSearchWifi')),
      );
      await tester.tap(find.byKey(const ValueKey('memberSearchWifi')));
      await tester.ensureVisible(
        find.byKey(const ValueKey('saveMemberSearch')),
      );
      await tester.tap(find.byKey(const ValueKey('saveMemberSearch')));
      await tester.pumpAndSettle();
      expect(service.saves, 1);
      expect(service.accounts['1001']!.lan, isTrue);
      expect(service.accounts['1001']!.wifi, isTrue);
      expect(service.accounts['1001']!.available, isTrue);
      expect(service.accounts['1001']!.betaTest, isTrue);
      expect(service.accounts['1001']!.server, isFalse);
      expect(service.accounts['1001']!.bluetooth, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.ensureVisible(
        find.byKey(const ValueKey('memberSearchStrategyInfo')),
      );
      await tester.tap(find.byKey(const ValueKey('memberSearchStrategyInfo')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.textContaining('Kontakt herstellen hat Vorrang.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Schließen'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('betaTestInfo')));
      await tester.tap(find.byKey(const ValueKey('betaTestInfo')));
      await tester.pump();
      expect(
        find.text(
          'Im Beta-Test werden Daten zur Fehlerkorrektur auf den zentralen Serven geladen.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 21));
      await tester.ensureVisible(find.byKey(const ValueKey('nearbyInfo')));
      await tester.tap(find.byKey(const ValueKey('nearbyInfo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nearbyStatus')), findsOneWidget);
      expect(find.textContaining('Mitglieder anderer Chapter'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      search.dispose();
      nearby.dispose();
      accounts.dispose();
    },
  );

  testWidgets(
    'Aware and Direct exclude each other, survive polling and reopen',
    (tester) async {
      final accounts = MembersController(FixtureProfiles());
      await accounts.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        accounts,
        startTimer: false,
        enabled: false,
      );
      final service = MemorySearchService()
        ..accounts['1001'] = const SearchChoices(
          wifi: true,
          aware: true,
          bluetooth: true,
          lan: true,
          mesh: true,
          strategy: 'automatic',
        );
      final search = MemberSearchController(service, accounts, nearby);
      Widget admin() => MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: AdminPage(
          settings: MemorySettings(),
          updates: AndroidAppUpdates(),
          memberSearch: search,
          privacyService: MemoryPrivacyService()
            ..notices['1001'] = PrivacyNotice.localized(
              AppLocalizations(const Locale('de')),
            ),
        ),
      );
      CheckboxListTile tile(String key) =>
          tester.widget<CheckboxListTile>(find.byKey(ValueKey(key)));
      Future<void> tap(String key) async {
        final finder = find.byKey(ValueKey(key));
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(admin());
      await tester.pumpAndSettle();
      expect(tile('memberSearchAware').value, isTrue);
      expect(tile('memberSearchAware').onChanged, isNotNull);
      expect(tile('memberSearchWifi').value, isFalse);
      expect(tile('memberSearchWifi').onChanged, isNull);
      await tap('memberSearchWifi');
      expect(tile('memberSearchWifi').value, isFalse);
      await tap('memberSearchAware');
      expect(tile('memberSearchWifi').onChanged, isNotNull);
      expect(tile('memberSearchAware').onChanged, isNotNull);
      await tap('memberSearchWifi');
      expect(tile('memberSearchAware').onChanged, isNull);
      await tap('memberSearchAware');
      expect(tile('memberSearchAware').value, isFalse);
      await search.resume();
      await tester.pump();
      expect(tile('memberSearchWifi').value, isTrue);
      expect(service.saves, 0);
      await tap('saveMemberSearch');
      expect(service.accounts['1001']!.wifi, isTrue);
      expect(service.accounts['1001']!.aware, isFalse);
      expect(service.accounts['1001']!.bluetooth, isTrue);
      expect(service.accounts['1001']!.lan, isTrue);
      expect(service.accounts['1001']!.mesh, isTrue);
      expect(service.accounts['1001']!.server, isFalse);
      expect(service.accounts['1001']!.google, isFalse);
      expect(service.accounts['1001']!.strategy, 'automatic');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(admin());
      await tester.pumpAndSettle();
      expect(tile('memberSearchWifi').value, isTrue);
      expect(tile('memberSearchAware').onChanged, isNull);
      await tap('memberSearchWifi');
      await tap('memberSearchAware');
      await tap('saveMemberSearch');
      expect(service.accounts['1001']!.aware, isTrue);
      expect(service.accounts['1001']!.wifi, isFalse);
      expect(service.saves, 2);
      await tester.pumpWidget(const SizedBox());
      search.dispose();
      nearby.dispose();
      accounts.dispose();
    },
  );

  testWidgets(
    'Opening the signed-in map starts stored server search without a start button',
    (tester) async {
      final store = MemoryMemberStore();
      final account = MembersController(FixtureProfiles(), store: store);
      await account.login('a', 'p', loadMembers: false);
      account.dispose();
      final location = FixtureLocation()..status = LocationAccess.granted;
      final nearby = FixtureNearbyApi();
      final service = MemorySearchService()
        ..accounts['1001'] = const SearchChoices(server: true);
      await tester.pumpWidget(
        BniApp(
          initialLocale: const Locale('de'),
          profileApi: FixtureProfiles(),
          privacyService: MemoryPrivacyService(),
          memberStore: store,
          nearbyApi: nearby,
          memberSearchService: service,
          settings: MemorySettings(),
          locationService: location,
          mapTileProvider: FixtureTiles(),
          chapterSource: FixtureChapters(),
        ),
      );
      await tester.pumpAndSettle();
      location.controller.add(fix(DateTime.now()));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(location.requests, 0);
      expect(nearby.publications, 1);
      expect(nearby.searches, 1);
      expect(find.byKey(const ValueKey('localConnectMenu')), findsNothing);
      expect(find.text('Bluetooth-Suche starten'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.saves, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Logged-out map and admin have no removed controls or search block',
    (tester) async {
      await tester.pumpWidget(
        BniApp(
          initialLocale: const Locale('de'),
          profileApi: FixtureProfiles(),
          privacyService: MemoryPrivacyService(),
          memberStore: MemoryMemberStore(),
          nearbyApi: FixtureNearbyApi(),
          memberSearchService: MemorySearchService(),
          settings: MemorySettings(),
          locationService: FixtureLocation(),
          mapTileProvider: FixtureTiles(),
          chapterSource: FixtureChapters(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('localConnectMenu')), findsNothing);
      expect(find.byKey(const ValueKey('nearbyVisibility')), findsNothing);
      expect(find.byKey(const ValueKey('nearbyInfo')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('adminMenu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('memberSearchTitle')), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.byType(Divider), findsNothing);
      expect(find.textContaining('anmelden'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
