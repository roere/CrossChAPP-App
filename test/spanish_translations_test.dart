import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/l10n/translation_catalog.dart';
import 'package:bni_app/l10n/translation_contract.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show app;
import 'support/language_selection.dart';

void main() {
  test(
    'Bundled Spanish is complete offline and preserves every placeholder',
    () {
      final catalog = TranslationCatalog.bundled;
      expect(catalog.languages.keys, containsAll(['de', 'en', 'es']));
      final messages = catalog.languages['es']!;
      for (final entry in translationParameters.entries) {
        expect(messages[entry.key], isNotEmpty, reason: entry.key);
        expect(
          TranslationCatalog.parameters(messages[entry.key]!),
          entry.value.toSet(),
          reason: entry.key,
        );
      }
      final strings = AppLocalizations(const Locale('es', 'MX'));
      expect(strings.myAccount, 'Mi cuenta');
      expect(strings.nearbyCount(1), '1 miembro cerca');
      expect(strings.nearbyCount(5), '5 miembros cerca');
      expect(
        strings.chapterContactsSave,
        'Guardar archivo de contactos (.vcf)',
      );
      expect(strings.close, 'Cerrar');
      expect(strings.save, 'Guardar');
      expect(strings.weekdayShort(3), 'MI');
    },
  );

  testWidgets(
    'Spanish device locale and three-way language menu retain the map',
    (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('es', 'MX')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Mi ubicación'), findsOneWidget);
      expect(find.text('Español'), findsNothing);
      expect(find.byTooltip('Idioma: Español'), findsOneWidget);
      final original = tester.state(find.byType(FlutterMap));
      await selectLanguage(tester, 'en');
      expect(find.text('My location'), findsOneWidget);
      await selectLanguage(tester, 'de');
      expect(find.text('Mein Standort'), findsOneWidget);
      await selectLanguage(tester, 'es');
      expect(find.text('Mi ubicación'), findsOneWidget);
      expect(tester.state(find.byType(FlutterMap)), same(original));
      expect(tester.takeException(), isNull);
    },
  );
}
