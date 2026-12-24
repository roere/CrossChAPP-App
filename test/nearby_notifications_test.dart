import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/settings/admin_page.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';
import 'support/member_search_fixtures.dart';
import 'support/nearby_fixtures.dart';
import 'support/settings_fixtures.dart';
import 'member_search_test.dart' show settleSearch, fix;

void main() {
  testWidgets(
    'Notification checkbox is explicit, saved per account, and reports blocked Android permission',
    (tester) async {
      final members = MembersController(FixtureProfiles());
      await members.login('a', 'p', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        members,
        startTimer: false,
        enabled: false,
      );
      final service = MemorySearchService()
        ..accounts['1001'] = const SearchChoices(bluetooth: true);
      final search = MemberSearchController(service, members, nearby);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: AdminPage(
            settings: MemorySettings(),
            updates: AndroidAppUpdates(),
            memberSearch: search,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box = find.byKey(const ValueKey('memberSearchNotifications'));
      expect(tester.widget<CheckboxListTile>(box).value, isFalse);
      expect(
        find.text(
          'Eine gemeinsame Benachrichtigung, höchstens alle 10 Minuten.',
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(box);
      await tester.tap(box);
      await tester.pump();
      expect(service.accounts['1001']!.notifications, isFalse);
      final save = find.byKey(const ValueKey('saveMemberSearch'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(service.accounts['1001']!.notifications, isTrue);
      service.state['foundNotificationsPermitted'] = false;
      await search.resume();
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Erlaube Benachrichtigungen für CrossChAPP in den Android-Einstellungen.',
        ),
        findsOneWidget,
      );
      expect((await service.load('1002')).notifications, isFalse);
      await tester.pumpWidget(const SizedBox());
      search.dispose();
      nearby.dispose();
      members.dispose();
    },
  );

  test('Foreground sends one bounded person batch without names, coordinates or profile loading; disabled choice sends nothing', () async {
    final members = MembersController(FixtureProfiles());
    await members.login('a', 'p', loadMembers: false);
    final clock = FakeNearbyClock(), now = DateTime.now();
    final api = FixtureNearbyApi(clock: clock)
      ..results = [
        for (var i = 0; i < 100; i++)
          nearbyMember(id: 'person_$i', now: now, clock: clock),
      ];
    final nearby = NearbyController(
      api,
      members,
      clock: () => now,
      monotonicClock: clock,
      startTimer: false,
      enabled: false,
    );
    final service = MemorySearchService()
      ..accounts['1001'] = const SearchChoices(server: true);
    final search = MemberSearchController(service, members, nearby);
    await settleSearch();
    nearby.updatePosition(fix(now));
    await settleSearch();
    await nearby.refresh();
    expect(nearby.members.length, 100);
    expect(service.alerts, isEmpty);
    await search.save(search.choices.copyWith(notifications: true));
    await settleSearch();
    expect(service.alerts.where((e) => e.$2.length == 100), isNotEmpty);
    final batch = service.alerts.lastWhere((e) => e.$2.length == 100);
    expect(batch.$1, '1001');
    expect(batch.$2.toSet(), {
      for (var i = 0; i < 100; i++) 'server:person_$i',
    });
    expect(api.profiles, 0);
    await search.save(search.choices.copyWith(notifications: false));
    final before = service.alerts.length;
    nearby.tick();
    await settleSearch();
    expect(service.alerts.length, before);
    search.dispose();
    nearby.dispose();
    members.dispose();
  });
}
