import 'dart:convert';

import 'package:bni_app/l10n/language_flag.dart';
import 'package:bni_app/l10n/translation_catalog.dart';
import 'package:bni_app/l10n/translation_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show app;
import 'translation_sync_test.dart' show bundle, Storage, Download, Release;

void main() {
  test(
    'Offline language package contains Germany, Union Jack and Spain artwork',
    () {
      final flags = TranslationCatalog.bundled.flags;
      expect(flags.keys, containsAll(['de', 'en', 'es']));
      expect(flags['de']!.layers.map((l) => l.color.toARGB32()), [
        0xff000000,
        0xffdd0000,
        0xffffce00,
      ]);
      expect(
        flags['en']!.layers.map((l) => l.color.toARGB32()),
        containsAll([0xff012169, 0xffffffff, 0xffc8102e]),
      );
      expect(
        flags['es']!.layers.map((l) => l.color.toARGB32()),
        containsAll([0xffaa151b, 0xfff1bf00]),
      );
    },
  );

  test('Centrally changed artwork is downloaded once and survives a restart with the texts', () async {
    final data = bundle();
    final art = jsonDecode(
      data['languages']['de']['messages']['crosschapp.language.flag'] as String,
    );
    art['layers'][0]['color'] = '#010101';
    data['languages']['de']['messages']['crosschapp.language.flag'] =
        jsonEncode(art);
    final store = Storage();
    final fetch = Download()..response = () async => jsonEncode(data);
    final first = TranslationSync(
      release: Release(55),
      storage: store,
      download: fetch,
    );
    await first.start();
    expect(
      first.catalog.flags['de']!.layers.first.color.toARGB32(),
      0xff010101,
    );
    first.dispose();
    final second = TranslationSync(
      release: Release(55),
      storage: store,
      download: fetch,
    );
    await second.start();
    expect(fetch.calls, 1);
    expect(
      second.catalog.flags['de']!.layers.first.color.toARGB32(),
      0xff010101,
    );
    second.dispose();
  });

  test('Malformed artwork rejects the whole download without replacing the usable offline package', () async {
    final store = Storage();
    final fetch = Download();
    final sync = TranslationSync(
      release: Release(55),
      storage: store,
      download: fetch,
    );
    final data = bundle();
    data['languages']['en']['messages']['crosschapp.language.flag'] =
        '{"url":"https://example.test/flag.svg"}';
    fetch.response = () async => jsonEncode(data);
    await sync.start();
    expect(store.writes, 0);
    expect(sync.catalog, same(TranslationCatalog.bundled));
    fetch.response = () async => jsonEncode(bundle());
    await sync.synchronize();
    expect(store.writes, 1);
    sync.dispose();
  });

  test(
    'Flag decoder bounds vector sizes, coordinates and external content',
    () {
      final source = TranslationCatalog
          .bundled
          .languages['de']!['crosschapp.language.flag']!;
      for (final mutate in <void Function(dynamic)>[
        (j) => j['width'] = 0,
        (j) => j['layers'] = [],
        (j) => j['layers'] = List.filled(65, j['layers'][0]),
        (j) => j['layers'][0]['points'][0] = [-1, 0],
        (j) => j['layers'][0]['color'] = 'url(https://example.test)',
        (j) => j['layers'][0]['url'] = 'https://example.test',
      ]) {
        final data = jsonDecode(source);
        mutate(data);
        expect(
          () => LanguageFlag.decode(jsonEncode(data)),
          throwsFormatException,
        );
      }
    },
  );

  testWidgets(
    'Only the active language has a flag in the aligned menu, including after switching at large text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(app(locale: const Locale('de')));
        await tester.pumpAndSettle();
        final selector = find.byKey(const ValueKey('languageSelection'));
        final current = find.byKey(const ValueKey('selectedLanguageFlag'));
        expect(find.byType(LanguageFlagIcon), findsOneWidget);
        expect(tester.getSize(current), const Size(24, 24));
        expect(tester.getSize(selector), const Size(48, 48));
        expect(find.byTooltip('Sprache: Deutsch'), findsOneWidget);
        expect(find.text('Deutsch'), findsNothing);
        const names = {'de': 'Deutsch', 'en': 'English', 'es': 'Español'};
        for (final active in names.keys) {
          await tester.tap(selector);
          await tester.pumpAndSettle();
          expect(find.byType(CheckedPopupMenuItem<String>), findsNothing);
          double? textLeft;
          for (final entry in names.entries) {
            final icon = find.byKey(ValueKey('languageFlag-${entry.key}'));
            expect(icon, entry.key == active ? findsOneWidget : findsNothing);
            final label = find.text(entry.value).last;
            final rect = tester.getRect(label);
            textLeft ??= rect.left;
            expect(rect.left, textLeft);
            expect(rect.right, lessThanOrEqualTo(360));
          }
          final icon = find.byKey(ValueKey('languageFlag-$active'));
          expect(tester.getSize(icon), const Size(24, 24));
          final next = active == 'de'
              ? 'en'
              : active == 'en'
              ? 'es'
              : 'en';
          await tester.tap(find.text(names[next]!).last);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(LanguageFlagIcon), findsOneWidget);
          expect(
            tester.widget<LanguageFlagIcon>(current).flag,
            same(TranslationCatalog.bundled.flags[next]),
          );
        }
        expect(find.text('My location'), findsOneWidget);
        expect(find.byType(LanguageFlagIcon), findsOneWidget);
        expect(find.byTooltip('Language: English'), findsOneWidget);
        final flag = tester.widget<LanguageFlagIcon>(current).flag;
        expect(flag, same(TranslationCatalog.bundled.flags['en']));
        await tester.pumpWidget(const SizedBox());
      }
    },
  );
}
