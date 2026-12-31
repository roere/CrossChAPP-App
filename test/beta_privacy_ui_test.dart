import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/privacy/privacy_notice.dart';
import 'package:bni_app/privacy/privacy_service.dart';
import 'package:bni_app/settings/admin_page.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';
import 'support/member_search_fixtures.dart';
import 'support/nearby_fixtures.dart';
import 'support/settings_fixtures.dart';

class OfflineWithdrawal extends MemoryPrivacyService {
  bool offline = true;
  int withdrawals = 0;
  @override
  Future<void> betaDecision(session, notice, bool enabled) async {
    if (!enabled) {
      withdrawals++;
      if (offline) throw StateError('synthetic offline');
    }
    await super.betaDecision(session, notice, enabled);
  }
}

Future<({MemberSearchController search, MemorySearchService service})> admin(
  WidgetTester tester,
  MemoryPrivacyService privacy, {
  bool enabled = false,
}) async {
  final accounts = MembersController(FixtureProfiles());
  await accounts.login('synthetic', 'synthetic', loadMembers: false);
  final nearby = NearbyController(
    FixtureNearbyApi(),
    accounts,
    startTimer: false,
    enabled: false,
  );
  final service = MemorySearchService()
    ..accounts['1001'] = SearchChoices(
      bluetooth: true,
      betaTest: enabled,
      betaConsentVersion: enabled ? PrivacyNotice.policyId : '',
    );
  final search = MemberSearchController(service, accounts, nearby);
  addTearDown(() {
    search.dispose();
    nearby.dispose();
    accounts.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('de'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: AdminPage(
        settings: MemorySettings(),
        updates: AndroidAppUpdates(),
        memberSearch: search,
        privacyService: privacy,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (search: search, service: service);
}

Future<void> tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Previously signed-in users confirm the same general notice before the first beta choice; reading alone never enables beta',
    (tester) async {
      final privacy = MemoryPrivacyService();
      final fixture = await admin(tester, privacy);
      await tap(tester, 'memberSearchBetaTest');
      expect(find.byKey(const ValueKey('privacyNoticeDialog')), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('privacyDialogAccept')),
            )
            .value,
        isFalse,
      );
      expect(fixture.service.accounts['1001']!.betaTest, isFalse);
      expect(privacy.betaChoices, isEmpty);
      await tap(tester, 'closePrivacyNotice');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('memberSearchBetaTest')),
            )
            .value,
        isFalse,
      );
      await tap(tester, 'memberSearchBetaTest');
      await tap(tester, 'privacyDialogAccept');
      await tap(tester, 'confirmPrivacyNotice');
      expect(fixture.service.saves, 0);
      expect(privacy.betaChoices, isEmpty);
      await tap(tester, 'saveMemberSearch');
      expect(privacy.betaChoices['1001'], isTrue);
      expect(
        fixture.service.accounts['1001']!.betaConsentVersion,
        PrivacyNotice.policyId,
      );
      expect(fixture.service.accounts['1001']!.betaTest, isTrue);
    },
  );
  testWidgets(
    'A login notice acknowledgement needs no additional beta confirmation dialog',
    (tester) async {
      final privacy = MemoryPrivacyService()
        ..notices['1001'] = PrivacyNotice.localized(
          AppLocalizations(const Locale('de')),
        );
      final fixture = await admin(tester, privacy);
      await tap(tester, 'memberSearchBetaTest');
      expect(find.byKey(const ValueKey('privacyNoticeDialog')), findsNothing);
      expect(privacy.betaChoices, isEmpty);
      expect(fixture.service.saves, 0);
      await tap(tester, 'saveMemberSearch');
      expect(privacy.betaChoices['1001'], isTrue);
      expect(fixture.service.accounts['1001']!.betaTest, isTrue);
    },
  );
  testWidgets(
    'Offline withdrawal stops locally immediately and can be retried by saving the disabled choice',
    (tester) async {
      final privacy = OfflineWithdrawal()
        ..notices['1001'] = PrivacyNotice.localized(
          AppLocalizations(const Locale('de')),
        );
      final fixture = await admin(tester, privacy, enabled: true);
      await tap(tester, 'memberSearchBetaTest');
      await tap(tester, 'saveMemberSearch');
      expect(fixture.service.accounts['1001']!.betaTest, isFalse);
      expect(fixture.service.accounts['1001']!.bluetooth, isTrue);
      expect(
        find.text(AppLocalizations(const Locale('de')).privacyUpdatePending),
        findsOneWidget,
      );
      privacy.offline = false;
      await tap(tester, 'saveMemberSearch');
      expect(privacy.withdrawals, 2);
      expect(privacy.betaChoices['1001'], isFalse);
      expect(fixture.service.accounts['1001']!.betaTest, isFalse);
    },
  );
}
