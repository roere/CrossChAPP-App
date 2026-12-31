import 'package:bni_app/privacy/privacy_service.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:bni_app/encounters/encounter_store.dart';
import 'package:bni_app/encounters/encounters_page.dart';
import 'package:bni_app/main.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chapter_directory_test.dart';
import 'encounters_test.dart' show person;
import 'support/map_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

Future<void> capture(WidgetTester tester, String name) async {
  if (Platform.environment['CROSSCHAPP_PREVIEW_FONTS'] == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('verification/encounters-2026-12-26/$name.png')
        .writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    final directory = Platform.environment['CROSSCHAPP_PREVIEW_FONTS'];
    if (directory == null) return;
    for (final (family, file) in [
      ('Ahem', 'Roboto-Regular.ttf'),
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final font = FontLoader(family)
        ..addFont(
          Future.value(
            ByteData.view(File('$directory/$file').readAsBytesSync().buffer),
          ),
        );
      await font.load();
    }
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'Superadmin header and encounter badge fit 320px at scale $scale; opening acknowledges the timeline',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final storage = MemoryMemberStore();
        final api = FixtureProfiles();
        final owner = await signedOwner(store: storage, profiles: api);
        owner.dispose();
        final encounters = MemoryEncounterStore();
        await encounters.command('1001', 'configure', {
          ...const EncounterConfig().toJson(),
          'enabled': true,
        });
        await encounters.command('1001', 'observe', {
          'people': [person('a' * 64)],
        });
        final directory = FixtureDirectory();
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('capture'),
            child: BniApp(
              initialLocale: const Locale('de'),
              profileApi: api,
              privacyService: MemoryPrivacyService(),
              memberStore: storage,
              loginStore: MemoryLoginStore(),
              chapterDirectoryApi: directory,
              encounterStore: encounters,
              encounterConfig: Future.value(const EncounterConfig()),
              nearbyApi: FixtureNearbyApi(),
              locationService: FixtureLocation(),
              mapTileProvider: FixtureTiles(),
              chapterSource: FixtureChapters(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final key in [
          'membersMenu',
          'encountersMenu',
          'substitutionsMenu',
          'adminMenu',
        ]) {
          final rect = tester.getRect(find.byKey(ValueKey(key)));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(320));
        }
        final badge = tester.widget<Badge>(find.byType(Badge));
        expect(badge.isLabelVisible, isTrue);
        expect(badge.backgroundColor, bniRed);
        if (scale == 1) await capture(tester, 'widget-home-superadmin');
        await tester.tap(find.byKey(const ValueKey('encountersMenu')));
        await tester.pumpAndSettle();
        expect(find.byType(EncountersPage), findsOneWidget);
        expect(find.text('Synthetische Person'), findsOneWidget);
        if (scale == 1) await capture(tester, 'widget-encounters');
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Badge>(find.byType(Badge)).isLabelVisible,
          isFalse,
        );
        await tester.tap(find.byKey(const ValueKey('substitutionsMenu')));
        await tester.pumpAndSettle();
        expect(find.byType(SubstitutionsPage), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('Ordinary accounts never get either experimental tab', (
    tester,
  ) async {
    final storage = MemoryMemberStore();
    final owner = await signedOwner(store: storage);
    owner.dispose();
    await tester.pumpWidget(
      BniApp(
        initialLocale: const Locale('de'),
        profileApi: FixtureProfiles(),
        privacyService: MemoryPrivacyService(),
        memberStore: storage,
        chapterDirectoryApi: FixtureDirectory()..allowed = false,
        encounterStore: MemoryEncounterStore(),
        encounterConfig: Future.value(const EncounterConfig()),
        nearbyApi: FixtureNearbyApi(),
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
        chapterSource: FixtureChapters(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('membersMenu')), findsOneWidget);
    expect(find.byKey(const ValueKey('encountersMenu')), findsNothing);
    expect(find.byKey(const ValueKey('substitutionsMenu')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
