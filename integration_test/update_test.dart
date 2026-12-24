import 'package:bni_app/main.dart';
import 'package:bni_app/updates/app_updates.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/map_fixtures.dart';

// Test-only share and APK: never distribute a QA binary containing the upload share.
const testShare = String.fromEnvironment('BNI_TEST_SHARE_URL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android worker finds a real newer release and Later persists', (
    tester,
  ) async {
    const channel = MethodChannel('de.koenigsforst.bni_app/updates');
    final feed = UpdateFeed.fromAddress(testShare);
    await tester.runAsync(
      () => channel.invokeMethod<void>('configure', {
        'feedUrl': feed.manifest.toString(),
      }),
    );

    // Deliberately never call "check" here: only the scheduled native worker
    // can fetch and cache the cloud manifest during this phase.
    final cached = await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (DateTime.now().isBefore(deadline)) {
        final value = await channel.invokeMapMethod<Object?, Object?>('cached');
        if (value != null) return value;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      return null;
    });
    expect(
      cached,
      isNotNull,
      reason: 'The native WorkManager must fetch the manifest',
    );
    final update = AvailableUpdate.fromMap(cached!, feed);
    final service = AndroidAppUpdates(shareUrl: testShare);
    await tester.pumpWidget(
      BniApp(
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
        chapterSource: FixtureChapters(),
        initialLocale: const Locale('de'),
        updateService: service,
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('updateNotice')));
    expect(
      find.text('Version ${update.versionName} ist verfügbar.'),
      findsOneWidget,
    );

    if (const bool.fromEnvironment('BNI_CAPTURE_UPDATE_PREVIEW')) {
      debugPrint('BNI_UPDATE_PREVIEW_READY');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 20)),
      );
    }

    await tester.tap(find.text('Später'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
    expect(await tester.runAsync(service.check), isNull);

    // Recreate the Flutter app; the native suppression must survive the UI session.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      BniApp(
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
        chapterSource: FixtureChapters(),
        initialLocale: const Locale('de'),
        updateService: service,
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('updateNotice')), findsNothing);
    expect(find.text('Mein Standort'), findsOneWidget);
  }, skip: testShare.isEmpty);
}
