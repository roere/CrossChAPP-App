import 'package:bni_app/main.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';

Future<void> showMap(
  WidgetTester tester,
  FixtureLocation location, {
  String language = 'de',
}) async {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await location.controller.close();
  });
  await tester.pumpWidget(
    BniApp(
      initialLocale: Locale(language),
      locationService: location,
      mapTileProvider: FixtureTiles(),
      chapterSource: FixtureChapters(),
    ),
  );
  await tester.pumpAndSettle();
}

DevicePosition position(double latitude, double longitude, {DateTime? time}) =>
    DevicePosition(
      latitude: latitude,
      longitude: longitude,
      accuracy: 12,
      timestamp: time ?? DateTime.now(),
    );

void main() {
  testWidgets(
    'Map is the start view; permission is requested only after a tap',
    (tester) async {
      final service = FixtureLocation();
      await showMap(tester, service);
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.byKey(const ValueKey('testButton')), findsNothing);
      expect(service.requests, 0);
      expect(find.byKey(const ValueKey('currentPosition')), findsNothing);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.byKey(const ValueKey('locationStatus')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('locateButton')));
      await tester.pumpAndSettle();
      expect(service.requests, 1);
      expect(service.listeners, 1);
    },
  );

  testWidgets(
    'GPS updates move the marker and camera; recenter restores a panned view',
    (tester) async {
      final service = FixtureLocation()..status = LocationAccess.granted;
      await showMap(tester, service);
      service.controller.add(position(50.94, 7.12));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('currentPosition')), findsOneWidget);
      expect(find.textContaining('50.94000, 7.12000'), findsOneWidget);
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(map.camera.center.latitude, closeTo(50.94, 0.00001));
      await tester.drag(find.byType(FlutterMap), const Offset(80, 40));
      await tester.pumpAndSettle();
      final panned = map.camera.center;
      service.controller.add(position(50.941, 7.122));
      await tester.pumpAndSettle();
      expect(map.camera.center, panned);
      expect(find.textContaining('50.94100, 7.12200'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('locateButton')));
      await tester.pumpAndSettle();
      expect(map.camera.center.latitude, closeTo(50.941, 0.00001));
    },
  );

  testWidgets(
    'Denied permission keeps the map usable and does not invent a position',
    (tester) async {
      final service = FixtureLocation()..requested = LocationAccess.denied;
      await showMap(tester, service);
      await tester.tap(find.byKey(const ValueKey('locateButton')));
      await tester.pumpAndSettle();
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.byKey(const ValueKey('currentPosition')), findsNothing);
      expect(service.listeners, 0);
      expect(find.byKey(const ValueKey('locationStatus')), findsNothing);
    },
  );

  testWidgets('Disabled location opens device settings', (tester) async {
    final service = FixtureLocation()..status = LocationAccess.disabled;
    await showMap(tester, service);
    expect(find.text('Standort einschalten'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('locateButton')));
    await tester.pumpAndSettle();
    expect(service.openedAppSettings, false);
    expect(service.requests, 0);
  });

  testWidgets('Permanently denied permission opens app settings', (
    tester,
  ) async {
    final service = FixtureLocation()..status = LocationAccess.deniedForever;
    await showMap(tester, service);
    await tester.tap(find.byKey(const ValueKey('locateButton')));
    await tester.pumpAndSettle();
    expect(service.openedAppSettings, true);
  });

  testWidgets(
    'Location listening stops in the background and restarts on resume',
    (tester) async {
      final service = FixtureLocation()..status = LocationAccess.granted;
      await showMap(tester, service);
      expect(service.listeners, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(service.cancellations, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(service.listeners, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(service.cancellations, 2);
    },
  );

  testWidgets('Old locations are labelled and not presented as a fresh fix', (
    tester,
  ) async {
    final service = FixtureLocation()..status = LocationAccess.granted;
    await showMap(tester, service);
    service.controller.add(
      position(
        50.94,
        7.12,
        time: DateTime.now().subtract(const Duration(minutes: 3)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Letzter bekannter Standort'), findsOneWidget);
    expect(find.text('Dein aktueller Standort'), findsNothing);
    final map = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!;
    expect(map.camera.zoom, 5.5);
  });

  testWidgets('English map is usable on a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final service = FixtureLocation();
    await showMap(tester, service, language: 'en');
    expect(find.byType(FlutterMap), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('locateButton')));
    expect(find.text('My location'), findsOneWidget);
    expect(find.byKey(const ValueKey('locationStatus')), findsNothing);
    expect(find.byKey(const ValueKey('nearbyStatus')), findsNothing);
    expect(find.byKey(const ValueKey('nearbyInfo')), findsNothing);
    expect(find.textContaining('Sign in under'), findsNothing);
    expect(find.byKey(const ValueKey('nearbyStatus')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('OSM credit opens the attribution page', (tester) async {
    final service = FixtureLocation();
    await showMap(tester, service);
    await tester.tap(find.byKey(const ValueKey('mapAttribution')));
    await tester.pumpAndSettle();
    expect(service.attributions, 1);
  });

  test('Invalid native coordinates are rejected', () {
    final value = <Object?, Object?>{
      'latitude': 50.94,
      'longitude': 7.12,
      'accuracy': 12.0,
      'timestamp': 1797150000000,
    };
    expect(DevicePosition.fromMap(value).latitude, 50.94);
    for (final change in [
      {'latitude': 91.0},
      {'longitude': double.nan},
      {'accuracy': -1},
      {'timestamp': 0},
    ]) {
      expect(
        () => DevicePosition.fromMap({...value, ...change}),
        throwsFormatException,
      );
    }
  });
}
