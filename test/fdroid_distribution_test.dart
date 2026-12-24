import 'package:bni_app/distribution.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:bni_app/settings/admin_page.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/member_search_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';
import 'support/settings_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('F-Droid build never invokes the Cloud update channel', () async {
    const channel = MethodChannel('de.koenigsforst.bni_app/updates');
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final feed = UpdateFeed.fromAddress(
      'https://cloud.roederstein.de/s/FixtureRead123',
    );
    final update = AvailableUpdate(
      versionCode: 99,
      versionName: '0.1.99',
      apkUrl: feed.manifest.resolve('BNI-App-0.1.99-build99.apk'),
    );
    final service = AndroidAppUpdates();
    expect(await service.check(), isNull);
    expect(await service.check(force: true), isNull);
    expect(await service.open(update), isFalse);
    await service.dismiss(update);
    expect(calls, isEmpty);
  }, skip: !isFdroidBuild);

  testWidgets(
    'F-Droid admin retains native radios and notifications without Google or APK controls',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final members = MembersController(FixtureProfiles());
      await members.login('synthetic', 'synthetic', loadMembers: false);
      final nearby = NearbyController(
        FixtureNearbyApi(),
        members,
        startTimer: false,
        enabled: false,
      );
      final service = MemorySearchService();
      final search = MemberSearchController(service, members, nearby);
      addTearDown(() {
        search.dispose();
        nearby.dispose();
        members.dispose();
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
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final key in [
        'downloadAddress',
        'saveSettings',
        'checkUpdates',
        'apkPublication',
        'memberSearchGoogle',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing);
      }
      for (final key in [
        'Bluetooth',
        'Aware',
        'Lan',
        'Mesh',
        'Wifi',
        'Server',
        'Notifications',
      ]) {
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(ValueKey('memberSearch$key')),
              )
              .onChanged,
          isNotNull,
          reason: key,
        );
      }
      await tester.pumpWidget(const SizedBox());
    },
    skip: !isFdroidBuild,
  );
}
