import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/settings/admin_page.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:bni_app/updates/installed_release.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';
import 'support/settings_fixtures.dart';

class IosInstalledFixture implements InstalledReleaseService {
  @override
  Future<InstalledVersion?> version() async =>
      const InstalledVersion('0.1.42', 43);
  @override
  Future<DateTime?> publication(String address) async => null;
}

void main() {
  testWidgets(
    'iOS shows its installed version and never offers an APK update',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final settings = MemorySettings();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: AdminPage(
            settings: settings,
            updates: AndroidAppUpdates(),
            installedRelease: IosInstalledFixture(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final key in [
        'downloadAddress',
        'saveSettings',
        'checkUpdates',
        'apkPublication',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing);
      }
      expect(
        find.text('CrossChAPP-Version: 0.1.42 (Build 43)'),
        findsOneWidget,
      );
      expect(await AndroidAppUpdates().check(), isNull);
      expect(settings.saves, 0);
    },
  );

  testWidgets(
    'iOS disables unavailable radios and opens system settings for notifications',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
          notifications: true,
        )
        ..state = {
          'supportedChannels': ['server'],
          'foundNotificationsSupported': true,
          'foundNotificationsPermitted': false,
          'foundNotificationMinimumSeconds': 600,
        };
      final search = MemberSearchController(service, accounts, nearby);
      var openedSettings = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AndroidMemberSearch.channel, (call) async {
            if (call.method == 'openAppSettings') {
              openedSettings++;
              return true;
            }
            throw MissingPluginException();
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(AndroidMemberSearch.channel, null);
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
            installedRelease: IosInstalledFixture(),
            memberSearch: search,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final channel in [
        'Bluetooth',
        'Aware',
        'Lan',
        'Mesh',
        'Google',
        'Wifi',
      ]) {
        final tile = tester.widget<CheckboxListTile>(
          find.byKey(ValueKey('memberSearch$channel')),
        );
        expect(tile.onChanged, isNull, reason: channel);
      }
      for (final channel in ['Server', 'Notifications']) {
        final tile = tester.widget<CheckboxListTile>(
          find.byKey(ValueKey('memberSearch$channel')),
        );
        expect(tile.onChanged, isNotNull, reason: channel);
      }
      final action = find.byKey(
        const ValueKey('memberSearchNotificationSettings'),
      );
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(openedSettings, 1);
      expect(find.textContaining('Android-Einstellungen'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
