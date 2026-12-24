import 'dart:async';

import 'package:bni_app/main.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';
import 'support/settings_fixtures.dart';

const readShare = 'https://cloud.roederstein.de/index.php/s/ReadOnlyFixture123';
final feed = UpdateFeed.fromAddress(readShare);
final available = AvailableUpdate(
  versionCode: 3,
  versionName: '0.1.2',
  apkUrl: feed.manifest.resolve('BNI-App-0.1.2-build3.apk'),
);

class FakeUpdates implements AppUpdateService {
  AvailableUpdate? result = available;
  bool fail = false;
  bool canOpen = true;
  int opened = 0;
  int dismissed = 0;
  int forcedChecks = 0;
  bool suppressed = false;
  Completer<AvailableUpdate?>? manualResponse;

  @override
  Future<AvailableUpdate?> check({bool force = false}) async {
    if (force) forcedChecks++;
    if (fail) throw Exception('offline');
    if (force && manualResponse != null) return manualResponse!.future;
    return suppressed && !force ? null : result;
  }

  @override
  Future<void> dismiss(AvailableUpdate update) async {
    dismissed++;
    suppressed = true;
  }

  @override
  Future<bool> open(AvailableUpdate update) async {
    opened++;
    return canOpen;
  }
}

Future<void> showApp(WidgetTester tester, FakeUpdates service) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    BniApp(
      locationService: FixtureLocation(),
      mapTileProvider: FixtureTiles(),
      chapterSource: FixtureChapters(),
      initialLocale: const Locale('de'),
      updateService: service,
      settings: MemorySettings(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openUpdateSettings(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('adminMenu')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('checkUpdates')));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Update checks follow the address saved in the admin menu', () async {
    const channel = MethodChannel('de.koenigsforst.bni_app/updates');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var address = readShare;
    final feeds = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'loadDownloadAddress':
          return address;
        case 'configure':
          feeds.add((call.arguments as Map)['feedUrl'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = AndroidAppUpdates();
    await service.check();
    address = 'https://cloud.roederstein.de/s/ChangedFixture123';
    await service.check();
    await service.check();
    expect(feeds, [
      feed.manifest.toString(),
      'https://cloud.roederstein.de/public.php/dav/files/ChangedFixture123/bni-app-update.json',
    ]);
  });

  test('Converts only the expected HTTPS read-share URLs', () {
    expect(
      feed.manifest.toString(),
      'https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json',
    );
    for (final url in [
      'http://cloud.roederstein.de/s/ReadOnlyFixture123',
      'https://another.example/s/ReadOnlyFixture123',
      '$readShare?secret=1',
      'https://user@cloud.roederstein.de/s/ReadOnlyFixture123',
      'https://cloud.roederstein.de/s/ReadOnlyFixture123/other',
    ]) {
      expect(() => UpdateFeed.fromAddress(url), throwsFormatException);
    }
  });

  test('Direct APK and DAV folder addresses resolve to the same update source', () {
    for (final address in [
      'https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/',
      'https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/BNI-App-0.1.2-build3.apk',
    ]) {
      expect(UpdateFeed.fromAddress(address).manifest, feed.manifest);
    }
    for (final path in ['../bad.apk', 'bad..apk', '%2e%2e/bad.apk']) {
      expect(
        () => UpdateFeed.fromAddress(
          'https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/$path',
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'Rejects an APK outside the configured share or a mismatched release',
    () {
      final map = <Object?, Object?>{
        'versionCode': 3,
        'versionName': '0.1.2',
        'apkUrl': available.apkUrl.toString(),
      };
      expect(AvailableUpdate.fromMap(map, feed).versionCode, 3);
      expect(
        () => AvailableUpdate.fromMap({
          ...map,
          'apkUrl': 'https://example.com/app.apk',
        }, feed),
        throwsFormatException,
      );
      expect(
        () => AvailableUpdate.fromMap({...map, 'versionCode': 4}, feed),
        throwsFormatException,
      );
      expect(
        () => AvailableUpdate.fromMap({...map, 'versionName': '../evil'}, feed),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'A new version is unobtrusive, translated and opens only on tap',
    (tester) async {
      final service = FakeUpdates();
      await showApp(tester, service);
      expect(find.text('Version 0.1.2 ist verfügbar.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.opened, 0);
      await tester.ensureVisible(find.text('Herunterladen'));
      await tester.tap(find.text('Herunterladen'));
      await tester.pumpAndSettle();
      expect(service.opened, 1);
      await tester.ensureVisible(find.text('EN'));
      await tester.tap(find.text('EN'));
      await tester.pumpAndSettle();
      expect(find.text('Version 0.1.2 is available.'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    },
  );

  testWidgets('Later dismisses the notice and leaves the map usable', (
    tester,
  ) async {
    final service = FakeUpdates();
    await showApp(tester, service);
    await tester.ensureVisible(find.text('Später'));
    await tester.tap(find.text('Später'));
    await tester.pumpAndSettle();
    expect(service.dismissed, 1);
    expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
    await tester.tap(find.byTooltip('Vergrößern'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('locateButton')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Offline and no update leave the normal screen quiet', (
    tester,
  ) async {
    await showApp(tester, FakeUpdates()..fail = true);
    expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byKey(const ValueKey('locateButton')), findsOneWidget);
  });

  testWidgets('An up-to-date app has no update notice', (tester) async {
    await showApp(tester, FakeUpdates()..result = null);
    expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Only a failed requested download shows a localized error', (
    tester,
  ) async {
    await showApp(tester, FakeUpdates()..canOpen = false);
    await tester.ensureVisible(find.text('Herunterladen'));
    await tester.tap(find.text('Herunterladen'));
    await tester.pumpAndSettle();
    expect(
      find.text('Der Download konnte nicht geöffnet werden.'),
      findsOneWidget,
    );
  });

  testWidgets('Update notice fits small screens with large text', (
    tester,
  ) async {
    await showApp(tester, FakeUpdates());
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Herunterladen'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('Explicit checks always request a fresh native check', () async {
    const channel = MethodChannel('de.koenigsforst.bni_app/updates');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final requests = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'check') {
        requests.add((call.arguments as Map)['force'] as bool);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = AndroidAppUpdates(shareUrl: readShare);
    await service.check();
    await service.check(force: true);
    await service.check(force: true);
    expect(requests, [false, true, true]);
  });

  test(
    'Explicit failures propagate while automatic failures stay quiet',
    () async {
      const channel = MethodChannel('de.koenigsforst.bni_app/updates');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (final malformed in [false, true]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'check') {
            if (malformed) return {'versionCode': 'invalid'};
            throw PlatformException(code: 'update_unavailable');
          }
          return null;
        });
        final service = AndroidAppUpdates(shareUrl: readShare);
        expect(await service.check(), isNull);
        await expectLater(
          service.check(force: true),
          malformed ? throwsFormatException : throwsA(isA<PlatformException>()),
        );
      }
    },
  );

  testWidgets(
    'Manual search shows progress, prevents duplicate checks and reports current',
    (tester) async {
      final service = FakeUpdates()..result = null;
      service.manualResponse = Completer<AvailableUpdate?>();
      await showApp(tester, service);
      await openUpdateSettings(tester);
      await tester.tap(find.byKey(const ValueKey('checkUpdates')));
      await tester.pump();
      expect(find.text('Suche nach Updates …'), findsOneWidget);
      expect(service.forcedChecks, 1);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const ValueKey('checkUpdates')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('downloadAddress')),
            )
            .enabled,
        isFalse,
      );
      service.manualResponse!.complete(null);
      await tester.pumpAndSettle();
      expect(find.text('Die App ist auf dem neuesten Stand.'), findsOneWidget);
      expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
      service.manualResponse = null;
      await tester.tap(find.byKey(const ValueKey('checkUpdates')));
      await tester.pumpAndSettle();
      expect(service.forcedChecks, 2);
      expect(service.opened, 0);
    },
  );

  testWidgets(
    'Manual search reveals a deferred update and downloads only on tap',
    (tester) async {
      final service = FakeUpdates()..suppressed = true;
      await showApp(tester, service);
      expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
      await openUpdateSettings(tester);
      await tester.tap(find.byKey(const ValueKey('checkUpdates')));
      await tester.pumpAndSettle();
      expect(find.text('Version 0.1.2 ist verfügbar.'), findsOneWidget);
      expect(service.opened, 0);
      await tester.ensureVisible(find.text('Herunterladen'));
      await tester.tap(find.text('Herunterladen'));
      await tester.pumpAndSettle();
      expect(service.opened, 1);
      await tester.tap(find.text('Später'));
      await tester.pumpAndSettle();
      expect(service.dismissed, 1);
      expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
      expect(find.text('Die App ist auf dem neuesten Stand.'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('checkUpdates')));
      await tester.pumpAndSettle();
      expect(find.text('Version 0.1.2 ist verfügbar.'), findsOneWidget);
      expect(service.forcedChecks, 2);
    },
  );

  testWidgets('Manual failure is explicit and retry can succeed', (
    tester,
  ) async {
    final service = FakeUpdates()..fail = true;
    await showApp(tester, service);
    await openUpdateSettings(tester);
    await tester.tap(find.byKey(const ValueKey('checkUpdates')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Die Update-Suche ist fehlgeschlagen.'),
      findsOneWidget,
    );
    expect(find.text('Die App ist auf dem neuesten Stand.'), findsNothing);
    service.fail = false;
    service.result = null;
    await tester.tap(find.byKey(const ValueKey('checkUpdates')));
    await tester.pumpAndSettle();
    expect(find.text('Die App ist auf dem neuesten Stand.'), findsOneWidget);
    expect(
      find.textContaining('Die Update-Suche ist fehlgeschlagen.'),
      findsNothing,
    );
  });

  testWidgets('Manual search fits a small English screen with large text', (
    tester,
  ) async {
    await showApp(tester, FakeUpdates()..result = null);
    await tester.tap(find.text('EN'));
    await tester.pumpAndSettle();
    await openUpdateSettings(tester);
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('checkUpdates')));
    await tester.tap(find.byKey(const ValueKey('checkUpdates')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('The app is up to date.'));
    expect(find.text('Check for updates'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Leaving settings during a manual check is safe', (tester) async {
    final service = FakeUpdates()..result = null;
    service.manualResponse = Completer<AvailableUpdate?>();
    await showApp(tester, service);
    await openUpdateSettings(tester);
    await tester.tap(find.byKey(const ValueKey('checkUpdates')));
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    service.manualResponse!.complete(available);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('locateButton')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
