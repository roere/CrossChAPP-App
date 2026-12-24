import 'package:bni_app/settings/admin_page.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:bni_app/updates/installed_release.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/settings_fixtures.dart';

class FixtureInstalled implements InstalledReleaseService {
  DateTime? published = DateTime.utc(2026, 12, 14, 20, 45, 12);
  @override
  Future<InstalledVersion?> version() async =>
      const InstalledVersion('0.1.14', 15);
  @override
  Future<DateTime?> publication(String address) async => published;
}

class NoUpdate implements AppUpdateService {
  @override
  Future<AvailableUpdate?> check({bool force = false}) async => null;
  @override
  Future<void> dismiss(AvailableUpdate value) async {}
  @override
  Future<bool> open(AvailableUpdate value) async => true;
}

void main() {
  for (final language in ['de', 'en']) {
    testWidgets(
      'Installed version and actual publication time appear above update check in $language',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: AdminPage(
              settings: MemorySettings(),
              updates: NoUpdate(),
              installedRelease: FixtureInstalled(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('0.1.14'), findsOneWidget);
        expect(
          find.textContaining(
            language == 'de' ? '14.12.2026 20:45:12' : '2026-12-14 20:45:12',
          ),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('installedVersion'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('apkPublication'))).dy,
          ),
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('apkPublication'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('checkUpdates'))).dy,
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'An unknown publication time does not invent an install date or disable update checks',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: AdminPage(
            settings: MemorySettings(),
            updates: NoUpdate(),
            installedRelease: FixtureInstalled()..published = null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Veröffentlichungszeitpunkt nicht verfügbar'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('checkUpdates')));
      await tester.pumpAndSettle();
      expect(find.text('Die App ist auf dem neuesten Stand.'), findsOneWidget);
    },
  );
}
