import 'support/language_selection.dart';

import 'package:bni_app/main.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';

BniApp app({Locale? locale}) => BniApp(
  initialLocale: locale,
  locationService: FixtureLocation(),
  mapTileProvider: FixtureTiles(),
  chapterSource: FixtureChapters(),
);

void main() {
  testWidgets('Map and branding are shown without the demo navigation', (
    tester,
  ) async {
    await tester.pumpWidget(app(locale: const Locale('de')));
    await tester.pumpAndSettle();
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(
      tester
          .widget<Image>(find.byKey(const ValueKey('brandingLogo')))
          .semanticLabel,
      'CrossChAPP',
    );
    expect(find.text('Mein Standort'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Demo'), findsNothing);
    expect(find.text('Hallo xxx'), findsNothing);
    expect(find.byKey(const ValueKey('testButton')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Language selection translates the map in both directions', (
    tester,
  ) async {
    await tester.pumpWidget(app(locale: const Locale('de')));
    await tester.pumpAndSettle();
    await selectLanguage(tester, 'en');
    await tester.pumpAndSettle();
    expect(find.text('My location'), findsOneWidget);
    expect(find.byTooltip('Admin menu'), findsOneWidget);
    expect(find.byType(FlutterMap), findsOneWidget);
    await selectLanguage(tester, 'de');
    await tester.pumpAndSettle();
    expect(find.text('Mein Standort'), findsOneWidget);
    expect(find.byTooltip('Admin-Menü'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Small screens and large text keep map controls usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(app(locale: const Locale('de')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('locateButton')));
    await tester.tap(find.byTooltip('Vergrößern'));
    await tester.pumpAndSettle();
    expect(find.text('Mein Standort'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('English device locale is selected automatically', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('My location'), findsOneWidget);
  });

  testWidgets('Unsupported device language falls back to German', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Mein Standort'), findsOneWidget);
  });
}
