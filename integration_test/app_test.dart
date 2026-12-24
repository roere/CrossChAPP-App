import 'package:bni_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/map_fixtures.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android: map controls, branding and both languages', (
    tester,
  ) async {
    await tester.pumpWidget(
      BniApp(
        initialLocale: const Locale('de'),
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
        chapterSource: FixtureChapters(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mein Standort'), findsOneWidget);
    expect(find.byKey(const ValueKey('brandingLogo')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Demo'), findsNothing);
    await tester.tap(find.text('EN'));
    await tester.pumpAndSettle();
    expect(find.text('My location'), findsOneWidget);
    await tester.tap(find.text('DE'));
    await tester.pumpAndSettle();
    expect(find.text('Mein Standort'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
