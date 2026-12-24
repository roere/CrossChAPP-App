import 'package:bni_app/main.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';

// Synthetic chapter only; not a copy of the live directory.
Map<String, dynamic> meetingJson() => {
  'ok': true,
  'schema_version': 1,
  'generated_at': '2026-12-13T12:00:00Z',
  'scope': 'local_active_chapters',
  'count': 1,
  'chapters': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': '12345',
      'name': 'Beispielchapter',
      'meeting_location': <String, dynamic>{
        'name': 'Beispielhotel',
        'street': 'Musterstraße 1',
        'postal_code': '01234',
        'city': 'Beispielstadt',
        'country_code': 'DE',
        'address': null,
      },
      'meeting_weekday': 3,
      'meeting_time': '06:45',
      'meeting_timezone': 'Europe/Berlin',
      'chapter_url': 'https://example.org/',
      'cached_at': '2026-12-12T10:00:00Z',
      'data_complete': true,
    },
  ],
};

ChapterMeeting example({
  String id = '12345',
  String name = 'Beispielchapter',
  double? latitude = 51.16,
  double? longitude = 10.45,
}) => ChapterMeeting(
  id: id,
  name: name,
  location: MeetingLocation(
    name: 'Beispielhotel',
    street: 'Musterstraße 1',
    postalCode: '01234',
    city: 'Beispielstadt',
    latitude: latitude,
    longitude: longitude,
  ),
  weekday: 3,
  time: '06:45',
  timezone: 'Europe/Berlin',
  dataComplete: true,
);

Future<void> showChapters(
  WidgetTester tester,
  List<ChapterMeeting> chapters, {
  String language = 'de',
}) async {
  await tester.pumpWidget(
    BniApp(
      initialLocale: Locale(language),
      chapters: chapters,
      locationService: FixtureLocation(),
      mapTileProvider: FixtureTiles(),
      chapterSource: FixtureChapters(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Fit includes widely separated venues on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await showChapters(tester, [
      example(),
      example(
        id: '67890',
        name: 'Fernes Beispielchapter',
        latitude: 35,
        longitude: 139,
      ),
    ]);
    await tester.tap(find.byTooltip('Chapter anzeigen'));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!;
    expect(
      controller.camera.visibleBounds.contains(const LatLng(51.16, 10.45)),
      isTrue,
    );
    expect(
      controller.camera.visibleBounds.contains(const LatLng(35, 139)),
      isTrue,
    );
    final fittedZoom = controller.camera.zoom;
    await tester.tap(find.byTooltip('Verkleinern'));
    await tester.pumpAndSettle();
    expect(controller.camera.zoom, lessThan(fittedZoom));
    expect(tester.takeException(), isNull);
  });

  test('Service contract preserves meeting time and unknown coordinates', () {
    final chapter = ChapterMeetingSnapshot.fromJson(meetingJson())
        .chapters
        .single;
    expect(
      chapter.location!.address,
      'Musterstraße 1\n01234 Beispielstadt\nDE',
    );
    expect(chapter.location!.hasCoordinates, isFalse);
    expect(chapter.weekday, 3);
    expect(chapter.time, '06:45');
    expect(chapter.timezone, 'Europe/Berlin');
    final missing = meetingJson();
    missing['chapters'][0]['meeting_location'] = null;
    missing['chapters'][0]['meeting_timezone'] = null;
    missing['chapters'][0]['data_complete'] = false;
    expect(
      ChapterMeetingSnapshot.fromJson(missing).chapters.single.location,
      isNull,
    );
  });

  test(
    'Optional coordinate extension enables markers, invalid positions do not',
    () {
      final json = meetingJson();
      json['chapters'][0]['meeting_location']['latitude'] = 51.16;
      json['chapters'][0]['meeting_location']['longitude'] = 10.45;
      expect(
        ChapterMeetingSnapshot.fromJson(json)
            .chapters
            .single
            .location!
            .hasCoordinates,
        isTrue,
      );
      for (final (lat, lon) in [
        (null, 10.0),
        (91.0, 10.0),
        (double.nan, 10.0),
        (51.0, double.infinity),
        (51.0, -181.0),
      ]) {
        expect(
          MeetingLocation(latitude: lat, longitude: lon).hasCoordinates,
          isFalse,
        );
      }
    },
  );

  test('Invalid chapter identity, duplicate entries and invalid weekly plans rejected', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (j) => j['schema_version'] = 2,
      (j) => j['scope'] = 'unknown',
      (j) => j['count'] = 0,
      (j) => j['chapters'][0]['meeting_weekday'] = 8,
      (j) => j['chapters'][0]['meeting_time'] = '25:00',
      (j) => j['chapters'][0]['id'] = '',
      (j) => j['chapters'][0]['cached_at'] = 'not-a-date',
      (j) {
        j['chapters'].add(j['chapters'][0]);
        j['count'] = 2;
      },
    ]) {
      final json = meetingJson();
      mutate(json);
      expect(
        () => ChapterMeetingSnapshot.fromJson(json),
        throwsFormatException,
      );
    }
  });

  testWidgets('No coordinates means no invented map marker', (tester) async {
    await showChapters(tester, [example(latitude: null, longitude: null)]);
    expect(find.byTooltip('Chapter: Beispielchapter'), findsNothing);
    expect(find.byKey(const ValueKey('showChapters')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('showChapters')));
    await tester.pumpAndSettle();
    final map = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!;
    expect(map.camera.zoom, 0);
    expect(find.byTooltip('Chapter: Beispielchapter'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chapter pin opens venue, address and local weekly schedule', (
    tester,
  ) async {
    await showChapters(tester, [example()]);
    await tester.tap(find.byTooltip('Chapter: Beispielchapter'));
    await tester.pumpAndSettle();
    expect(find.text('Beispielhotel'), findsOneWidget);
    expect(find.text('Musterstraße 1\n01234 Beispielstadt'), findsOneWidget);
    expect(find.text('Mittwoch · 06:45 · Europe/Berlin'), findsOneWidget);
    expect(find.textContaining('Feiertage und Ausnahmen'), findsOneWidget);
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    expect(find.text('Beispielhotel'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chapters sharing one venue remain individually visible', (
    tester,
  ) async {
    await showChapters(tester, [
      example(),
      example(id: '67890', name: 'Zweites Chapter'),
    ]);
    await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
    await tester.pumpAndSettle();
    expect(find.text('Beispielchapter'), findsOneWidget);
    expect(find.text('Zweites Chapter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('English venue details support a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await showChapters(tester, [example()], language: 'en');
    await tester.tap(find.byTooltip('Chapter: Beispielchapter'));
    await tester.pumpAndSettle();
    expect(find.text('Wednesday · 06:45 · Europe/Berlin'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Fit-chapters action supports a single venue without losing location control',
    (tester) async {
      await showChapters(tester, [example()]);
      await tester.tap(find.byTooltip('Chapter anzeigen'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Chapter: Beispielchapter'), findsOneWidget);
      expect(find.byKey(const ValueKey('locateButton')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
