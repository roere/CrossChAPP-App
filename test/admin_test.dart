import 'package:bni_app/main.dart';
import 'package:bni_app/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';
import 'support/settings_fixtures.dart';

Future<void> openAdmin(WidgetTester tester, MemorySettings store) async {
  await tester.pumpWidget(
    BniApp(
      locationService: FixtureLocation(),
      mapTileProvider: FixtureTiles(),
      chapterSource: FixtureChapters(),
      initialLocale: const Locale('de'),
      settings: store,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('adminMenu')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Admin shows the preconfigured address and keeps saved changes', (
    tester,
  ) async {
    final settings = MemorySettings();
    await openAdmin(tester, settings);
    final field = find.byKey(const ValueKey('downloadAddress'));
    expect(
      tester.widget<TextFormField>(field).controller!.text,
      defaultDownloadAddress,
    );
    const changed = 'https://cloud.roederstein.de/s/ChangedFixture123';
    await tester.enterText(field, '  $changed  ');
    await tester.pump();
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('checkUpdates')))
          .onPressed,
      isNull,
    );
    expect(
      find.text(
        'Speichere die geänderte Downloadadresse vor der Update-Suche.',
      ),
      findsOneWidget,
    );
    expect(settings.saves, 0);
    await tester.tap(find.byKey(const ValueKey('saveSettings')));
    await tester.pumpAndSettle();
    expect(settings.address, changed);
    expect(settings.saves, 1);
    expect(find.byKey(const ValueKey('locateButton')), findsOneWidget);
    expect(find.text('Downloadadresse gespeichert.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('adminMenu')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(field).controller!.text, changed);
    await tester.enterText(field, defaultDownloadAddress);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(settings.address, changed);
    expect(settings.saves, 1);
  });

  testWidgets('Invalid addresses cannot replace the saved source', (
    tester,
  ) async {
    final settings = MemorySettings();
    await openAdmin(tester, settings);
    await tester.enterText(
      find.byKey(const ValueKey('downloadAddress')),
      'http://example.com/app.apk',
    );
    await tester.tap(find.byKey(const ValueKey('saveSettings')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Bitte einen gültigen HTTPS-Link der Röderstein-Cloud angeben.',
      ),
      findsOneWidget,
    );
    expect(settings.saves, 0);
    expect(settings.address, defaultDownloadAddress);
  });

  testWidgets('A save error leaves the address editable', (tester) async {
    final settings = MemorySettings()..failSave = true;
    await openAdmin(tester, settings);
    await tester.tap(find.byKey(const ValueKey('saveSettings')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Die Adresse konnte nicht gespeichert werden. Bitte erneut versuchen.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('downloadAddress')), findsOneWidget);
    expect(settings.saves, 0);
  });

  testWidgets('Admin translates to English and supports large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      BniApp(
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
        chapterSource: FixtureChapters(),
        initialLocale: const Locale('en'),
        settings: MemorySettings(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('adminMenu')));
    await tester.tap(find.byKey(const ValueKey('adminMenu')));
    await tester.pumpAndSettle();
    expect(find.text('Admin menu'), findsOneWidget);
    expect(find.text('APK download address'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('saveSettings')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
