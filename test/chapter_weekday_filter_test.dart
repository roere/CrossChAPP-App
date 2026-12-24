import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/chapter_markers.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/map/location_map.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';

const barKey = ValueKey('chapterWeekdayFilter');
const timeKey = ValueKey('chapterTimeFilter');
const onlineKey = ValueKey('chapterOnlineFilter');
const dayCycleKey = ValueKey('chapterDayCycleFilter');
Finder day(int value) => find.byKey(ValueKey(('weekdayFilterDay', value)));
Set<int> selected(WidgetTester tester) => {
  for (var value = 1; value <= 5; value++)
    if (tester
            .widget<Semantics>(
              find.byKey(ValueKey(('weekdayFilterSelection', value))),
            )
            .properties
            .selected ==
        true)
      value,
};
Set<String> visible(WidgetTester tester) => tester
    .widget<ChapterMarkers>(find.byType(ChapterMarkers))
    .chapters
    .map((chapter) => chapter.id)
    .toSet();

void expectFilterBackground(WidgetTester tester, Finder filter, bool all) {
  final button = tester.widget<TextButton>(
    find.descendant(of: filter, matching: find.byType(TextButton)),
  );
  final colors = Theme.of(tester.element(filter)).colorScheme;
  expect(
    button.style!.backgroundColor!.resolve({}),
    all ? colors.secondaryContainer : colors.surface,
  );
}

ChapterMeeting chapter(
  String id,
  int? weekday, {
  double latitude = 50.94,
  String? time,
  String? timezone,
  String? meetingType,
  String? name,
}) => ChapterMeeting(
  id: id,
  name: name ?? 'Chapter $id',
  weekday: weekday,
  time: time,
  timezone: timezone,
  meetingType: meetingType,
  location: MeetingLocation(latitude: latitude, longitude: 7.12),
);

Future<void> show(
  WidgetTester tester,
  FixtureLocation location,
  List<ChapterMeeting> chapters, {
  String language = 'de',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: LocationMap(
          location: location,
          tileProvider: FixtureTiles(),
          chapters: chapters,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

FixtureLocation locationFor(WidgetTester tester) {
  final location = FixtureLocation()..status = LocationAccess.granted;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await location.controller.close();
  });
  return location;
}

void main() {
  testWidgets(
    'All days start selected above GPS; filtering splits co-located chapters without moving the map',
    (tester) async {
      final location = locationFor(tester);
      final chapters = [
        chapter('1', 1),
        chapter('2', 2),
        chapter('3', 3, latitude: 50.9403),
        chapter('4', null, latitude: 50.9406),
      ];
      await show(tester, location, chapters);
      location.controller.add(
        DevicePosition(
          latitude: 50.94,
          longitude: 7.12,
          accuracy: 10,
          timestamp: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();
      expect(selected(tester), {1, 2, 3, 4, 5});
      expect(day(6), findsNothing);
      expect(day(7), findsNothing);
      expect(find.text('früh,spät'), findsOneWidget);
      expect(visible(tester), {'1', '2', '3', '4'});
      expect(
        tester.getBottomLeft(find.byKey(barKey)).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('locationStatus'))).dy,
        ),
      );
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      final center = map.camera.center, zoom = map.camera.zoom;
      await tester.tap(day(1));
      await tester.pumpAndSettle();
      expect(visible(tester), {'2', '3'});
      expect(find.byTooltip('Chapter: Chapter 2'), findsOneWidget);
      expect(find.byKey(const ValueKey('currentPosition')), findsOneWidget);
      expect(map.camera.center, center);
      expect(map.camera.zoom, zoom);
      expect(location.requests, 0);
      expect(location.listeners, 1);
      await show(tester, location, chapters, language: 'en');
      expect(find.text('MON'), findsOneWidget);
      expect(selected(tester), {2, 3, 4, 5});
      expect(visible(tester), {'2', '3'});
      expect(location.listeners, 1);
      await tester.tap(day(1));
      await tester.pumpAndSettle();
      expect(visible(tester), {'1', '2', '3', '4'});
    },
  );

  testWidgets(
    'Empty selection hides every chapter; new data and fit bounds obey retained selection',
    (tester) async {
      final location = locationFor(tester);
      await show(tester, location, [
        chapter('1', 1),
        chapter('2', 2),
        chapter('3', null),
      ]);
      for (var value = 1; value <= 5; value++) {
        await tester.tap(day(value));
        await tester.pumpAndSettle();
      }
      expect(selected(tester), isEmpty);
      expect(visible(tester), isEmpty);
      expect(find.byKey(const ValueKey('showChapters')), findsOneWidget);
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(map.camera.zoom, greaterThan(0));
      await tester.tap(find.byKey(const ValueKey('showChapters')));
      await tester.pumpAndSettle();
      expect(map.camera.zoom, 0);
      expect(visible(tester), isEmpty);
      await show(tester, location, []);
      expect(find.byKey(const ValueKey('showChapters')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('showChapters')));
      await tester.pumpAndSettle();
      expect(map.camera.zoom, 0);
      await tester.tap(day(1));
      await tester.pumpAndSettle();
      await show(tester, location, [
        chapter('4', 1, latitude: 51.5),
        chapter('5', 2, latitude: 54.0),
        chapter('6', null),
      ]);
      expect(selected(tester), {1});
      expect(visible(tester), {'4'});
      expect(
        tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController,
        same(map),
      );
      await tester.tap(find.byKey(const ValueKey('showChapters')));
      await tester.pumpAndSettle();
      expect(map.camera.center.latitude, closeTo(51.5, .00001));
      expect(map.camera.zoom, lessThanOrEqualTo(15));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Compact day cycle, time and online controls stay inside a narrow screen with large text',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final location = locationFor(tester);
      await show(tester, location, [chapter('1', 5, time: '07:00')]);
      expect(
        tester.getRect(find.byKey(onlineKey)).right,
        lessThanOrEqualTo(384),
      );
      expect(
        find
            .byType(SingleChildScrollView)
            .evaluate()
            .every(
              (element) =>
                  (element.widget as SingleChildScrollView).scrollDirection ==
                  Axis.vertical,
            ),
        isTrue,
      );
      tester.view.physicalSize = const Size(320, 480);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await show(tester, location, [
        chapter('1', 5, time: '07:00'),
      ], language: 'en');
      expect(find.byKey(dayCycleKey), findsOneWidget);
      expect(day(1), findsNothing);
      for (final finder in [
        find.byKey(dayCycleKey),
        find.byKey(timeKey),
        find.byKey(onlineKey),
      ]) {
        expect(tester.getRect(finder).left, greaterThanOrEqualTo(16));
        expect(tester.getRect(finder).right, lessThanOrEqualTo(304));
      }
      await tester.ensureVisible(find.byKey(timeKey));
      expect(
        tester.getCenter(find.byKey(timeKey)).dx,
        inInclusiveRange(0, 320),
      );
      final size = tester.getSize(find.byKey(timeKey));
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(find.text('early'), findsOneWidget);
      expect(visible(tester), {'1'});
      expect(tester.getSize(find.byKey(timeKey)), size);
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(find.text('late'), findsOneWidget);
      expect(visible(tester), isEmpty);
      expect(tester.getSize(find.byKey(timeKey)), size);
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(find.text('early,late'), findsOneWidget);
      expect(tester.getSize(find.byKey(timeKey)), size);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Time cycle uses chapter-local 09:00 boundary, combines weekdays and updates fit bounds',
    (tester) async {
      final location = locationFor(tester);
      final chapters = [
        chapter('1', 1, time: '00:00', latitude: 51),
        chapter('2', 2, time: '08:59', latitude: 51),
        chapter('3', 1, time: '09:00', latitude: 54, timezone: 'Asia/Tokyo'),
        chapter('4', 2, time: '23:59', latitude: 54),
        chapter('5', 1),
        chapter('6', 6, time: '07:00'),
        chapter('7', 7, time: '19:00'),
        chapter('8', null),
      ];
      await show(tester, location, chapters);
      expect(visible(tester), {'1', '2', '3', '4', '5', '8'});
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      final center = map.camera.center, zoom = map.camera.zoom;
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(find.text('früh'), findsOneWidget);
      expect(visible(tester), {'1', '2'});
      expect(map.camera.center, center);
      expect(map.camera.zoom, zoom);
      await tester.tap(day(2));
      await tester.pumpAndSettle();
      expect(visible(tester), {'1'});
      await show(tester, location, chapters, language: 'en');
      expect(find.text('early'), findsOneWidget);
      expect(selected(tester).contains(2), isFalse);
      await tester.tap(find.byKey(const ValueKey('showChapters')));
      await tester.pumpAndSettle();
      expect(map.camera.center.latitude, closeTo(51, .00001));
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(find.text('late'), findsOneWidget);
      expect(visible(tester), {'3'});
      await tester.tap(find.byKey(const ValueKey('showChapters')));
      await tester.pumpAndSettle();
      expect(map.camera.center.latitude, closeTo(54, .00001));
      await show(tester, location, [
        chapter('9', 1, time: '17:00'),
      ], language: 'en');
      expect(visible(tester), {'9'});
      expect(find.text('late'), findsOneWidget);
      await show(tester, location, chapters, language: 'en');
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(find.text('early,late'), findsOneWidget);
      expect(visible(tester), {'1', '3', '5'});
      await tester.tap(day(2));
      await tester.pumpAndSettle();
      expect(visible(tester), {'1', '2', '3', '4', '5', '8'});
      expect(location.requests, 0);
      expect(location.listeners, 1);
    },
  );

  testWidgets(
    'Three meeting formats use confirmed type, combine with time and days, and retain selection on refresh and locale change',
    (tester) async {
      final location = locationFor(tester);
      final chapters = [
        chapter('1', 1, time: '08:00', latitude: 51, meetingType: 'in_person'),
        chapter('2', 1, time: '08:00', latitude: 54, meetingType: 'online'),
        chapter('3', 2, time: '09:00', latitude: 51, meetingType: 'hybrid'),
        chapter(
          '4',
          2,
          time: '08:00',
          latitude: 51,
          name: 'ONLINE in name only',
        ),
        chapter('5', 2, time: '09:00', latitude: 54, meetingType: 'online'),
      ];
      await show(tester, location, chapters);
      expect(
        tester.widget<Semantics>(find.byKey(onlineKey)).properties.value,
        'Online- und Präsenz-Chapter',
      );
      expect(visible(tester), {'1', '2', '3', '4', '5'});
      expectFilterBackground(tester, find.byKey(onlineKey), true);
      expect(
        find.descendant(
          of: find.byKey(onlineKey),
          matching: find.byIcon(Icons.location_on_outlined),
        ),
        findsOneWidget,
      );
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      final center = map.camera.center, zoom = map.camera.zoom;
      await tester.tap(find.byKey(onlineKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'2', '5'});
      expectFilterBackground(tester, find.byKey(onlineKey), false);
      expect(
        find.descendant(
          of: find.byKey(onlineKey),
          matching: find.byIcon(Icons.location_on_outlined),
        ),
        findsNothing,
      );
      expect(
        tester.widget<Semantics>(find.byKey(onlineKey)).properties.value,
        'Nur Online-Chapter',
      );
      expect(map.camera.center, center);
      expect(map.camera.zoom, zoom);
      await tester.tap(find.byKey(onlineKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'1', '3', '4'});
      expectFilterBackground(tester, find.byKey(onlineKey), false);
      expect(
        find.descendant(
          of: find.byKey(onlineKey),
          matching: find.byIcon(Icons.location_on_outlined),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<Semantics>(find.byKey(onlineKey)).properties.value,
        'Keine Online-Chapter',
      );
      expect(map.camera.center, center);
      expect(map.camera.zoom, zoom);
      await tester.tap(find.byKey(const ValueKey('showChapters')));
      await tester.pumpAndSettle();
      expect(map.camera.center.latitude, closeTo(51, .00001));
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'1', '4'});
      await tester.tap(day(1));
      await tester.pumpAndSettle();
      expect(visible(tester), {'4'});
      await show(tester, location, chapters, language: 'en');
      expect(
        tester.widget<Semantics>(find.byKey(onlineKey)).properties.value,
        'No online chapters',
      );
      expect(find.text('early'), findsOneWidget);
      expect(visible(tester), {'4'});
      await tester.tap(find.byKey(timeKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'3'});
      await tester.tap(find.byKey(onlineKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'3', '5'});
      expect(
        tester.widget<Semantics>(find.byKey(onlineKey)).properties.value,
        'Online and in-person chapters',
      );
      final bounds = tester.getRect(find.byKey(onlineKey));
      await tester.tap(find.byKey(onlineKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'5'});
      expect(tester.getRect(find.byKey(onlineKey)), bounds);
      await tester.tap(find.byKey(onlineKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'3'});
      expect(tester.getRect(find.byKey(onlineKey)), bounds);
      await tester.tap(find.byKey(onlineKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'3', '5'});
      expect(location.requests, 0);
      expect(location.listeners, 1);
    },
  );
  testWidgets(
    'Compact day button cycles All Monday to Friday All; resizing retains partial and empty selection',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final location = locationFor(tester);
      final chapters = [
        for (var value = 1; value <= 5; value++) chapter('$value', value),
      ];
      await show(tester, location, chapters);
      expect(find.text('Alle'), findsOneWidget);
      expect(visible(tester), {'1', '2', '3', '4', '5'});
      for (var value = 1; value <= 5; value++) {
        await tester.tap(find.byKey(dayCycleKey));
        await tester.pumpAndSettle();
        expect(visible(tester), {'$value'});
      }
      await tester.tap(find.byKey(dayCycleKey));
      await tester.pumpAndSettle();
      expect(find.text('Alle'), findsOneWidget);
      expect(visible(tester), {'1', '2', '3', '4', '5'});
      tester.view.physicalSize = const Size(800, 800);
      await tester.pumpAndSettle();
      expect(find.byKey(dayCycleKey), findsNothing);
      await tester.tap(day(1));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      expect(find.text('4 Tage'), findsOneWidget);
      expect(visible(tester), {'2', '3', '4', '5'});
      await tester.tap(find.byKey(dayCycleKey));
      await tester.pumpAndSettle();
      expect(find.text('MO'), findsOneWidget);
      expect(visible(tester), {'1'});
      tester.view.physicalSize = const Size(800, 800);
      await tester.pumpAndSettle();
      expect(selected(tester), {1});
      await tester.tap(day(1));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      expect(find.text('Keine'), findsOneWidget);
      expect(visible(tester), isEmpty);
      await tester.tap(find.byKey(dayCycleKey));
      await tester.pumpAndSettle();
      expect(visible(tester), {'1'});
      expect(tester.takeException(), isNull);
    },
  );
}
