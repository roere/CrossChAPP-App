import 'dart:io';
import 'dart:ui' as ui;

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/chapter_markers.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/map/marker_labels.dart';
import 'package:bni_app/nearby/nearby_clusters.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'support/nearby_fixtures.dart';

// Synthetic records and a tile-free map: no directory requests, geolocation,
// stored profiles, member sessions or invented positions are involved.
const _center = LatLng(50.95, 7.12);
const _mapSize = Size(800, 600);
const _captureKey = ValueKey('syntheticChapterMapCapture');
const _pinCaptureKey = ValueKey('syntheticChapterPinCapture');
const _captureDirectory = String.fromEnvironment('CHAPTER_MARKER_CAPTURE_DIR');
// For readable optional screenshots, supply a local font path. No production
// font assets or platform font assumptions are required for ordinary tests.
const _captureFontPath = String.fromEnvironment('CHAPTER_MARKER_TEST_FONT');

ChapterMeeting _chapter({
  String id = '1',
  String name = 'BNI Alpha Business (Musterstadt)',
  LatLng? point = _center,
  int? weekday = 3,
  String? city = 'Musterstadt',
  String? meetingType,
}) => ChapterMeeting(
  id: id,
  name: name,
  location: point == null
      ? null
      : MeetingLocation(
          name: 'Synthetischer Treffpunkt',
          city: city,
          latitude: point.latitude,
          longitude: point.longitude,
        ),
  weekday: weekday,
  time: '06:45',
  timezone: 'Europe/Berlin',
  dataComplete: true,
  meetingType: meetingType,
);

MapCamera _camera(double zoom, {Size size = _mapSize}) => MapCamera(
  crs: const Epsg3857(),
  center: _center,
  zoom: zoom,
  rotation: 0,
  nonRotatedSize: size,
  maxZoom: 19,
);

LatLng _offsetPoint(Offset offset, {double zoom = 13}) {
  final camera = _camera(zoom);
  return camera.unprojectAtZoom(camera.projectAtZoom(_center) + offset);
}

Finder _pin(ChapterMeeting chapter) => find.byKey(
  ValueKey((
    'chapterMarker',
    (chapter.location!.latitude!, chapter.location!.longitude!),
  )),
);
// Measure the painted pin, not the larger IconButton touch target. The weekday
// may legitimately use the otherwise empty space above the visible pin head.
Finder _paintedPin(ChapterMeeting chapter) => find.descendant(
  of: _pin(chapter),
  matching: find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is ChapterPinPainter,
  ),
);
Finder _name(String id) => find.byKey(ValueKey(('chapterName', id)));
Finder _weekday(String id) => find.byKey(ValueKey(('chapterWeekday', id)));

String _text(WidgetTester tester, Finder finder) {
  final widget = tester.widget(finder);
  if (widget is Text) return widget.data ?? widget.textSpan!.toPlainText();
  return tester
      .widgetList<Text>(
        find.descendant(of: finder, matching: find.byType(Text)),
      )
      .map((text) => text.data ?? text.textSpan!.toPlainText())
      .join(' ');
}

Future<MapController> _show(
  WidgetTester tester,
  List<ChapterMeeting> chapters, {
  double zoom = 13,
  String language = 'de',
  Size size = _mapSize,
  double textScale = 1,
  List<LatLng> otherMarkerPositions = const [],
  List<NearbyCluster> nearbyGroups = const [],
  List<ChapterMeeting> chapterDirectory = const [],
  ValueChanged<ChapterMeeting>? onOpenChapter,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = MapController();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        fontFamily: _captureFontPath.isEmpty
            ? null
            : 'ChapterMarkerScreenshotFont',
        // Shader-backed ink animation is unrelated to marker geometry and is
        // not available in every host widget-test engine asset bundle.
        splashFactory: NoSplash.splashFactory,
      ),
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: RepaintBoundary(
          key: _captureKey,
          child: FlutterMap(
            mapController: controller,
            options: MapOptions(
              initialCenter: _center,
              initialZoom: zoom,
              maxZoom: 19,
              backgroundColor: const Color(0xFFF0F2F4),
            ),
            children: [
              ChapterMarkers(
                chapters: chapters,
                otherMarkerPositions: otherMarkerPositions,
                nearbyGroups: nearbyGroups,
                chapterDirectory: chapterDirectory,
                onOpenChapter: onOpenChapter,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

List<String> _visibleNames(WidgetTester tester) =>
    tester
        .widgetList(
          find.byWidgetPredicate((widget) {
            final key = widget.key;
            return key is ValueKey &&
                key.value is (String, String) &&
                (key.value as (String, String)).$1 == 'chapterName';
          }),
        )
        .map(
          (widget) => ((widget.key! as ValueKey).value as (String, String)).$2,
        )
        .toList()
      ..sort();

void _expectLabelsClear(WidgetTester tester, List<ChapterMeeting> chapters) {
  final labels = <Rect>[], pins = <Rect>[];
  final viewport = tester.getRect(find.byKey(_captureKey));
  for (final chapter in chapters) {
    if (chapter.location?.hasCoordinates == true &&
        _pin(chapter).evaluate().isNotEmpty) {
      pins.add(tester.getRect(_paintedPin(chapter)));
    }
    for (final finder in [_weekday(chapter.id), _name(chapter.id)]) {
      if (finder.evaluate().isEmpty) continue;
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(viewport.left));
      expect(rect.top, greaterThanOrEqualTo(viewport.top));
      expect(rect.right, lessThanOrEqualTo(viewport.right));
      expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
      labels.add(rect);
    }
  }
  for (var index = 0; index < labels.length; index++) {
    for (final other in labels.skip(index + 1)) {
      expect(labels[index].overlaps(other), isFalse);
    }
    for (final pin in pins) {
      expect(labels[index].overlaps(pin), isFalse);
    }
  }
}

Future<({Uint8List pixels, Uint8List png, int width, int height})> _raster(
  WidgetTester tester,
  Key key,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final result = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final result = (
      pixels: Uint8List.fromList(raw!.buffer.asUint8List()),
      png: Uint8List.fromList(png!.buffer.asUint8List()),
      width: image.width,
      height: image.height,
    );
    image.dispose();
    return result;
  });
  return result!;
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (_captureDirectory.isEmpty) return;
  final image = await _raster(tester, _captureKey);
  await tester.runAsync(() async {
    final directory = Directory(_captureDirectory);
    await directory.create(recursive: true);
    await File('${directory.path}/$name.png').writeAsBytes(image.png);
  });
}

int _countColor(Uint8List pixels, Color color) {
  final argb = color.toARGB32();
  final red = (argb >> 16) & 255;
  final green = (argb >> 8) & 255;
  final blue = argb & 255;
  var result = 0;
  for (var at = 0; at < pixels.length; at += 4) {
    if (pixels[at] == red &&
        pixels[at + 1] == green &&
        pixels[at + 2] == blue &&
        pixels[at + 3] == 255) {
      result++;
    }
  }
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_captureFontPath.isNotEmpty) {
    setUpAll(() async {
      final data = ByteData.sublistView(
        await File(_captureFontPath).readAsBytes(),
      );
      for (final family in ['ChapterMarkerScreenshotFont', 'Roboto']) {
        final font = FontLoader(family)..addFont(Future.value(data));
        await font.load();
      }
    });
  }

  test(
    'Meeting type remains optional and strictly identifies online chapters',
    () {
      final json = <String, dynamic>{
        'id': '1',
        'name': 'BNI Online Plus',
        'data_complete': true,
      };
      expect(ChapterMeeting.fromJson(json).isOnline, isFalse);
      for (final (type, online) in [
        (null, false),
        ('online', true),
        ('hybrid', false),
        ('in_person', false),
      ]) {
        final chapter = ChapterMeeting.fromJson({
          ...json,
          'meeting_type': type,
        });
        expect(chapter.meetingType, type);
        expect(chapter.isOnline, online);
      }
      for (final invalid in ['unknown', true, false, 1, <String>[]]) {
        expect(
          () => ChapterMeeting.fromJson({...json, 'meeting_type': invalid}),
          throwsFormatException,
        );
      }
    },
  );

  test('Map names strip canonical BNI suffixes and keep other places', () {
    for (final (source, city, expected) in [
      ('BNI Alpha Business (Musterstadt)', 'Musterstadt', 'Alpha Business'),
      ('Alpha Business BNI', 'Musterstadt', 'Alpha Business'),
      ('Königsforst BNI (Overath)', 'Rösrath-Forsbach', 'Königsforst'),
      ('Alpha BNI (Anderer Chapterort)', 'Musterstadt', 'Alpha'),
      ('(BNI) Alpha Business', 'Musterstadt', 'Alpha Business'),
      ('bni Alpha Business', 'Musterstadt', 'Alpha Business'),
      ('Albnia Business', 'Musterstadt', 'Albnia Business'),
      ('Alpha (Anderer Ort)', 'Musterstadt', 'Alpha (Anderer Ort)'),
      ('Alpha (Musterstadt)', null, 'Alpha (Musterstadt)'),
      ('BNI Online Plus', 'Musterstadt', 'Online Plus'),
    ]) {
      expect(chapterMapName(_chapter(name: source, city: city)), expected);
    }
  });

  testWidgets(
    'Pin paint contains BNI red, a black outline and a white interior',
    (tester) async {
      final captures = <Uint8List>[];
      for (final online in [false, true]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: _pinCaptureKey,
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: ChapterPin(online: online),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final image = await _raster(tester, _pinCaptureKey);
        expect(
          _countColor(image.pixels, const Color(0xFFCF1633)),
          greaterThan(50),
        );
        expect(_countColor(image.pixels, Colors.black), greaterThan(10));
        expect(_countColor(image.pixels, Colors.white), greaterThan(10));
        captures.add(image.pixels);
        if (_captureDirectory.isNotEmpty) {
          await tester.runAsync(() async {
            final directory = Directory(_captureDirectory);
            await directory.create(recursive: true);
            await File(
              '${directory.path}/pin-${online ? 'online-at' : 'regular'}.png',
            ).writeAsBytes(image.png);
          });
        }
      }
      expect(captures[1], isNot(orderedEquals(captures[0])));
    },
  );

  for (final language in ['de', 'en']) {
    testWidgets(
      'Weekday sits above and the cleaned chapter name below in $language',
      (tester) async {
        final chapter = _chapter();
        await _show(tester, [chapter], language: language);
        expect(_pin(chapter), findsOneWidget);
        expect(_weekday(chapter.id), findsOneWidget);
        expect(_name(chapter.id), findsOneWidget);
        expect(_text(tester, _name(chapter.id)), 'Alpha Business');
        expect(
          _text(tester, _weekday(chapter.id)),
          language == 'de' ? 'MI' : 'WED',
        );
        final pin = tester.getRect(_paintedPin(chapter));
        final weekday = tester.getRect(_weekday(chapter.id));
        expect(
          pin.top - weekday.bottom,
          closeTo(2, .1),
          reason: 'The weekday sits immediately above the painted pin head.',
        );
        expect(
          tester.getRect(_name(chapter.id)).top,
          greaterThanOrEqualTo(pin.bottom),
        );
        final marker = tester.widget<ChapterMarkers>(
          find.byType(ChapterMarkers),
        );
        expect(marker.chapters.single.location!.latitude, _center.latitude);
        expect(marker.chapters.single.location!.longitude, _center.longitude);
        _expectLabelsClear(tester, [chapter]);
        await _capture(tester, 'single-$language-zoom13');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Zoom threshold changes labels without moving chapter pins', (
    tester,
  ) async {
    final chapter = _chapter();
    final controller = await _show(tester, [
      chapter,
    ], zoom: ChapterMarkers.labelMinZoom - .01);
    expect(_name(chapter.id), findsNothing);
    expect(_weekday(chapter.id), findsNothing);
    final before = tester.getRect(_pin(chapter));
    controller.move(_center, ChapterMarkers.labelMinZoom);
    await tester.pumpAndSettle();
    expect(_name(chapter.id), findsOneWidget);
    expect(_weekday(chapter.id), findsOneWidget);
    expect(tester.getRect(_pin(chapter)), before);
    await _capture(tester, 'single-zoom-threshold');
  });

  test(
    'Person chapter labels retain the canonical town and never infer one',
    () {
      expect(
        nearbyChapterMapName('Königsforst BNI (Overath)'),
        'Königsforst (Overath)',
      );
      expect(
        nearbyChapterMapName(
          'BNI Alpha',
          chapter: _chapter(
            name: 'Königsforst BNI (Overath)',
            city: 'Anderer Treffpunkt',
          ),
        ),
        'Königsforst (Overath)',
      );
      expect(
        nearbyChapterMapName(
          'BNI Alpha',
          chapter: _chapter(name: 'BNI Alpha', city: 'Köln'),
        ),
        'Alpha (Köln)',
      );
      expect(nearbyChapterMapName('BNI Alpha'), 'Alpha');
      expect(nearbyChapterMapName('BNInnovation'), 'BNInnovation');
      expect(nearbyMapFirstName('  René  Röderstein '), 'René');
    },
  );

  testWidgets(
    'Person captions share chapter styles and disappear below the same zoom',
    (tester) async {
      final person = nearbyMember(
        clock: FakeNearbyClock(),
        chapterName: 'Königsforst BNI (Overath)',
      );
      final group = NearbyCluster([person], _center);
      final map = await _show(tester, [], zoom: 12.9, nearbyGroups: [group]);
      final first = find.byKey(ValueKey(('personFirstName', person.id)));
      final chapter = find.byKey(ValueKey(('personChapter', person.id)));
      expect(first, findsNothing);
      map.move(_center, 13);
      await tester.pumpAndSettle();
      expect(_text(tester, first), 'Nähe');
      expect(_text(tester, chapter), 'Königsforst (Overath)');
      expect(tester.widget<Text>(first).style?.fontSize, 12);
      expect(tester.widget<Text>(first).style?.fontWeight, FontWeight.w700);
      expect(tester.widget<Text>(chapter).style?.fontWeight, FontWeight.w600);
      expect(
        tester.getBottomLeft(first).dy,
        lessThanOrEqualTo(_mapSize.height / 2 - 48 - 2),
      );
      expect(tester.getTopLeft(chapter).dy, _mapSize.height / 2 + 6);
      await _capture(tester, 'person-captions-zoom13');
    },
  );

  testWidgets(
    'Person captions avoid chapter pins but may cover the GPS exclusion area',
    (tester) async {
      final person = nearbyMember(
        clock: FakeNearbyClock(),
        chapterName: 'BNI Alpha (Musterstadt)',
      );
      final group = NearbyCluster([person], _center);
      final first = find.byKey(ValueKey(('personFirstName', person.id)));
      final caption = find.byKey(ValueKey(('personChapter', person.id)));
      await _show(tester, [_chapter()], nearbyGroups: [group]);
      expect(first, findsNothing);
      expect(caption, findsNothing);
      await _show(
        tester,
        [],
        nearbyGroups: [group],
        otherMarkerPositions: [_center],
      );
      expect(first, findsOneWidget);
      expect(caption, findsOneWidget);
    },
  );

  testWidgets(
    'Groups and viewport edges never acquire a misleading person caption',
    (tester) async {
      final person = nearbyMember(clock: FakeNearbyClock());
      final second = nearbyMember(clock: FakeNearbyClock(), id: 'second');
      final first = find.byKey(ValueKey(('personFirstName', person.id)));
      await _show(
        tester,
        [],
        nearbyGroups: [
          NearbyCluster([person, second], _center),
        ],
      );
      expect(first, findsNothing);
      await _show(
        tester,
        [],
        textScale: 2,
        nearbyGroups: [
          NearbyCluster([person], _offsetPoint(const Offset(385, 0))),
        ],
      );
      expect(first, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Missing weekday keeps the name without inventing a schedule', (
    tester,
  ) async {
    final chapter = _chapter(weekday: null);
    await _show(tester, [chapter]);
    expect(_name(chapter.id), findsOneWidget);
    expect(_weekday(chapter.id), findsNothing);
    expect(find.textContaining('Montag'), findsNothing);
    expect(find.textContaining('Monday'), findsNothing);
    _expectLabelsClear(tester, [chapter]);
  });

  testWidgets('Missing coordinates create neither a pin nor map labels', (
    tester,
  ) async {
    final chapter = _chapter(point: null);
    await _show(tester, [chapter]);
    expect(find.byType(ChapterPin), findsNothing);
    expect(_name(chapter.id), findsNothing);
    expect(_weekday(chapter.id), findsNothing);
  });

  testWidgets('Only an explicit online meeting uses the white at sign', (
    tester,
  ) async {
    for (final (name, type, expected) in [
      ('BNI Alpha', 'online', true),
      ('BNI Online Plus', null, false),
      ('BNI Online Plus', 'in_person', false),
      ('BNI Alpha', 'hybrid', false),
    ]) {
      await _show(tester, [_chapter(name: name, meetingType: type)]);
      expect(
        tester.widget<ChapterPin>(find.byType(ChapterPin)).online,
        expected,
      );
    }
    await _show(tester, [_chapter(point: null, meetingType: 'online')]);
    expect(find.byType(ChapterPin), findsNothing);
  });

  testWidgets(
    'Shared venues use the online at sign only for all-online chapters',
    (tester) async {
      for (final secondType in ['online', 'in_person']) {
        await _show(tester, [
          _chapter(meetingType: 'online'),
          _chapter(id: '2', meetingType: secondType),
        ]);
        expect(
          tester.widget<ChapterPin>(find.byType(ChapterPin)).online,
          secondType == 'online',
        );
        expect(_visibleNames(tester), isEmpty);
      }
    },
  );

  testWidgets('Viewport edges cull labels while retaining a visible pin', (
    tester,
  ) async {
    final edge = _chapter(id: '1', point: _offsetPoint(const Offset(-398, 0)));
    final offscreen = _chapter(
      id: '2',
      point: _offsetPoint(const Offset(900, 0)),
    );
    await _show(tester, [edge, offscreen]);
    expect(_pin(edge), findsOneWidget);
    expect(_name(edge.id), findsNothing);
    expect(_weekday(edge.id), findsNothing);
    expect(_pin(offscreen), findsNothing);
    expect(_name(offscreen.id), findsNothing);
    expect(_weekday(offscreen.id), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Collision choice is stable across API order and zoom reveals names',
    (tester) async {
      final chapters = [
        for (var index = 0; index < 3; index++)
          _chapter(
            id: '${index + 1}',
            name: 'BNI ${['Alpha', 'Bravo', 'Delta'][index]} Business',
            point: _offsetPoint(Offset((index - 1) * 50, 0)),
          ),
      ];
      final controller = await _show(tester, chapters);
      final overview = _visibleNames(tester);
      expect(overview, isNotEmpty);
      expect(overview.length, lessThan(chapters.length));
      _expectLabelsClear(tester, chapters);
      await _capture(tester, 'crowded-zoom13');
      controller.move(_center, 15);
      await tester.pumpAndSettle();
      final expanded = _visibleNames(tester);
      expect(expanded, hasLength(chapters.length));
      _expectLabelsClear(tester, chapters);
      await _capture(tester, 'crowded-zoom15');
      await _show(tester, chapters.reversed.toList());
      expect(_visibleNames(tester), overview);
      _expectLabelsClear(tester, chapters);
    },
  );

  testWidgets('Very close chapter heads hide colliding captions until zoomed', (
    tester,
  ) async {
    final chapters = [
      for (var index = 0; index < 3; index++)
        _chapter(
          id: '${index + 1}',
          name: 'BNI ${['Alpha', 'Bravo', 'Delta'][index]} Business',
          point: _offsetPoint(Offset((index - 1) * 35, 0)),
        ),
    ];
    final controller = await _show(tester, chapters);
    expect(_visibleNames(tester), isEmpty);
    expect(find.byType(ChapterPin), findsNWidgets(chapters.length));
    _expectLabelsClear(tester, chapters);
    await _capture(tester, 'very-close-zoom13');
    controller.move(_center, 16);
    await tester.pumpAndSettle();
    expect(_visibleNames(tester), hasLength(chapters.length));
    _expectLabelsClear(tester, chapters);
    await _capture(tester, 'very-close-zoom16');
  });

  testWidgets(
    'Other map pins reserve their area without disabling chapter taps',
    (tester) async {
      final chapter = _chapter();
      final opened = <String>[];
      await _show(
        tester,
        [chapter],
        otherMarkerPositions: [_center],
        onOpenChapter: (chapter) => opened.add(chapter.id),
      );
      expect(_name(chapter.id), findsNothing);
      expect(_weekday(chapter.id), findsNothing);
      await tester.tap(_pin(chapter));
      await tester.pumpAndSettle();
      expect(opened, ['1']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Shared venues retain their count and choose individual chapters',
    (tester) async {
      final first = _chapter(), second = _chapter(id: '2', name: 'BNI Beta');
      final opened = <String>[];
      await _show(tester, [
        first,
        second,
      ], onOpenChapter: (c) => opened.add(c.id));
      expect(find.byType(ChapterPin), findsOneWidget);
      expect(_name(first.id), findsNothing);
      expect(_name(second.id), findsNothing);
      final badge = tester.widget<Badge>(find.byType(Badge));
      expect(badge.isLabelVisible, isTrue);
      await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
      await tester.pumpAndSettle();
      expect(find.text(first.name), findsOneWidget);
      expect(find.text(second.name), findsOneWidget);
      await tester.tap(find.text(second.name));
      await tester.pumpAndSettle();
      expect(opened, ['2']);
      expect(find.byType(ListTile), findsNothing);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'Narrow map measures actual text scale $scale without clipping',
      (tester) async {
        final chapters = [
          _chapter(name: 'BNI Synthetisches Netzwerkchapter (Musterstadt)'),
          _chapter(
            id: '2',
            name: 'BNI Beta',
            point: _offsetPoint(const Offset(120, 0)),
          ),
        ];
        await _show(
          tester,
          chapters,
          size: const Size(320, 480),
          language: 'en',
          textScale: scale,
        );
        _expectLabelsClear(tester, chapters);
        expect(find.byType(ChapterPin), findsNWidgets(chapters.length));
        await _capture(tester, 'narrow-en-scale${scale.toInt()}');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
