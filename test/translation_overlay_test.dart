import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/l10n/framework_localizations.dart';
import 'package:bni_app/l10n/translation_catalog.dart';
import 'package:bni_app/l10n/translation_overlay.dart';
import 'package:bni_app/l10n/translation_sync.dart';

import 'translation_sync_test.dart' show Release, Storage, Download, bundle;

class Counter extends StatefulWidget {
  const Counter({super.key});
  @override
  State<Counter> createState() => _CounterState();
}

class _CounterState extends State<Counter> {
  int count = 0;
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => count++),
    child: Text('counter $count'),
  );
}

void main() {
  testWidgets(
    'overlay retains existing view, reports progress, then exposes same state',
    (tester) async {
      final gate = Completer<String>(),
          store = Storage(),
          fetch = Download()..response = () => gate.future;
      final sync = TranslationSync(
        release: Release(42),
        storage: store,
        download: fetch,
      );
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: sync,
          builder: (context, _) => MaterialApp(
            locale: const Locale('de'),
            supportedLocales: sync.catalog.locales,
            localizationsDelegates: [
              CatalogLocalizationsDelegate(sync.catalog),
              ...catalogFrameworkDelegates,
            ],
            home: TranslationOverlay(
              sync: sync,
              child: const Scaffold(body: Counter()),
            ),
          ),
        ),
      );
      await tester.tap(find.text('counter 0'));
      await tester.pump();
      final state = tester.state(find.byType(Counter));
      final pending = sync.start();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Sprachen werden geladen …'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      expect(tester.state(find.byType(Counter)), same(state));
      gate.complete(jsonEncode(bundle()));
      await pending;
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('counter 1'), findsOneWidget);
      expect(tester.state(find.byType(Counter)), same(state));
      await tester.pumpWidget(const SizedBox());
      sync.dispose();
    },
  );
  testWidgets(
    'new and framework-unsupported language stays usable with complete app texts',
    (tester) async {
      final data = bundle();
      data['languages']['zz'] = jsonDecode(jsonEncode(data['languages']['en']));
      data['languages']['zz']['native_name'] = 'Fixture';
      final catalog = TranslationCatalog.parse(data);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zz'),
          supportedLocales: catalog.locales,
          localizationsDelegates: [
            CatalogLocalizationsDelegate(catalog),
            ...catalogFrameworkDelegates,
          ],
          home: Builder(
            builder: (context) =>
                Scaffold(body: Text(AppLocalizations.of(context).close)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Close'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
