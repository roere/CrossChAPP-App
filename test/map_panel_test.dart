import 'support/language_selection.dart';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/main.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/map/resizable_map_layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';

final handle = find.byKey(const ValueKey('locationPanelHandle'));
final map = find.byKey(const ValueKey('fixtureMap'));

Future<void> showLayout(WidgetTester tester, {String language = 'de'}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const Scaffold(
        body: ResizableMapLayout(
          map: ColoredBox(key: ValueKey('fixtureMap'), color: Colors.green),
          details: SizedBox(height: 220, child: Text('Fixture details')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Drag enlarges the actual map continuously and clamps at both ends',
    (tester) async {
      await showLayout(tester);
      final before = tester.getSize(map).height;
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(0, 25)); // Cross the touch slop.
      await tester.pump();
      final first = tester.getSize(map).height;
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(tester.getSize(map).height - first, closeTo(50, .1));
      await gesture.moveBy(const Offset(0, 1000));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(map).height, greaterThan(before + 150));
      expect(tester.getSize(handle).height, 48);
      expect(tester.getBottomLeft(map).dy, tester.getTopLeft(handle).dy);
      await tester.drag(handle, const Offset(0, -1000));
      await tester.pumpAndSettle();
      expect(tester.getSize(map).height, greaterThanOrEqualTo(600 * .52));
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['de', 'en']) {
    testWidgets('Tap and keyboard restore the panel in $language', (
      tester,
    ) async {
      await showLayout(tester, language: language);
      final before = tester.getSize(map).height;
      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(tester.getSize(map).height, greaterThan(before));
      expect(
        find.bySemanticsLabel(
          language == 'de'
              ? 'Standortbereich einblenden'
              : 'Show location panel',
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.getSize(map).height, closeTo(before, .1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Scrolling details does not resize or pan the map', (
    tester,
  ) async {
    await showLayout(tester);
    final before = tester.getRect(map);
    final beforeHandle = tester.getRect(handle);
    await tester.drag(
      find.byKey(const ValueKey('locationPanelScroll')),
      const Offset(0, -120),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(map), before);
    expect(tester.getRect(handle), beforeHandle);
  });

  testWidgets(
    'GPS keeps updating while collapsed without resetting map or height',
    (tester) async {
      final service = FixtureLocation()..status = LocationAccess.granted;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await service.controller.close();
      });
      await tester.pumpWidget(
        BniApp(
          locationService: service,
          mapTileProvider: FixtureTiles(),
          chapterSource: FixtureChapters(),
        ),
      );
      service.controller.add(
        DevicePosition(
          latitude: 50.94,
          longitude: 7.12,
          accuracy: 10,
          timestamp: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();
      final realMap = find.byType(FlutterMap);
      final controller = tester.widget<FlutterMap>(realMap).mapController!;
      await tester.drag(realMap, const Offset(40, 20));
      await tester.pumpAndSettle();
      final center = controller.camera.center, zoom = controller.camera.zoom;
      final before = tester.getSize(realMap).height;
      await tester.drag(handle, const Offset(0, 1000));
      await tester.pumpAndSettle();
      final collapsed = tester.getSize(realMap).height;
      expect(collapsed, greaterThan(before));
      service.controller.add(
        DevicePosition(
          latitude: 50.95,
          longitude: 7.13,
          accuracy: 5,
          timestamp: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(realMap).height, collapsed);
      expect(controller.camera.center, center);
      expect(controller.camera.zoom, zoom);
      expect(service.listeners, 1);
      expect(service.requests, 0);
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('mapAttribution'))).dy,
        lessThanOrEqualTo(tester.getBottomLeft(realMap).dy),
      );
      await selectLanguage(tester, 'en');
      await tester.pumpAndSettle();
      expect(tester.getSize(realMap).height, collapsed);
      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(find.textContaining('50.95000, 7.13000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Rotation and large text keep the handle and controls reachable',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await showLayout(tester, language: 'en');
      await tester.drag(handle, const Offset(0, 600));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();
      expect(tester.getRect(handle).bottom, lessThanOrEqualTo(320));
      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(tester.getSize(map).height, greaterThanOrEqualTo(320 * .52));
      expect(tester.takeException(), isNull);
    },
  );
}
