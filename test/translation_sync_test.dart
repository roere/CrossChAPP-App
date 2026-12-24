import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/l10n/translation_catalog.dart';
import 'package:bni_app/l10n/translation_sync.dart';
import 'package:bni_app/updates/installed_release.dart';

Map<String, dynamic> bundle() =>
    jsonDecode(jsonEncode(TranslationCatalog.bundled.data))
        as Map<String, dynamic>;

class Release implements InstalledReleaseService {
  Release(this.code);
  final int code;
  @override
  Future<InstalledVersion?> version() async =>
      InstalledVersion('fixture', code);
  @override
  Future<DateTime?> publication(String address) async => null;
}

class Storage implements TranslationStorage {
  String? value;
  int writes = 0;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async {
    writes++;
    if (fail) throw FileSystemException('fixture');
    value = next;
  }
}

class Download implements TranslationDownload {
  int calls = 0;
  Future<String> Function()? response;
  @override
  Future<String> fetch(void Function(int, int?) progress) async {
    calls++;
    progress(5, 10);
    return response == null ? jsonEncode(bundle()) : response!();
  }
}

void main() {
  test(
    'complete central overrides survive restart and sync runs once per release',
    () async {
      final store = Storage(), fetch = Download();
      final data = bundle();
      data['languages']['de']['messages']['crosschapp.common.close'] = 'Fertig';
      fetch.response = () async => jsonEncode(data);
      final first = TranslationSync(
        release: Release(42),
        storage: store,
        download: fetch,
      );
      await first.start();
      expect(
        AppLocalizations(const Locale('de'), first.catalog).close,
        'Fertig',
      );
      expect(store.writes, 1);
      first.dispose();
      final second = TranslationSync(
        release: Release(42),
        storage: store,
        download: fetch,
      );
      await second.start();
      await second.synchronize();
      expect(fetch.calls, 1);
      expect(
        AppLocalizations(const Locale('de'), second.catalog).close,
        'Fertig',
      );
      second.dispose();
      final update = TranslationSync(
        release: Release(43),
        storage: store,
        download: fetch,
      );
      await update.start();
      expect(fetch.calls, 2);
      update.dispose();
    },
  );
  test('interrupted update keeps complete APK catalog and retries without losing old cache', () async {
    final store = Storage()
          ..value = jsonEncode({'release': 41, 'catalog': bundle()}),
        fetch = Download()..response = () async => '{"schema_version":1';
    final before = store.value;
    final sync = TranslationSync(
      release: Release(42),
      storage: store,
      download: fetch,
    );
    await sync.start();
    expect(identical(sync.catalog, TranslationCatalog.bundled), true);
    expect(store.value, before);
    expect(sync.downloading, false);
    fetch.response = () async => jsonEncode(bundle());
    await sync.synchronize();
    expect(jsonDecode(store.value!)['release'], 42);
    expect(fetch.calls, 2);
    sync.dispose();
  });
  test('write failure never activates download and does not mark first installation done', () async {
    final store = Storage()..fail = true, fetch = Download();
    final data = bundle();
    data['languages']['de']['messages']['crosschapp.common.close'] = 'Changed';
    fetch.response = () async => jsonEncode(data);
    final sync = TranslationSync(
      release: Release(42),
      storage: store,
      download: fetch,
    );
    await sync.start();
    expect(store.value, isNull);
    expect(
      AppLocalizations(const Locale('de'), sync.catalog).close,
      'Schließen',
    );
    store.fail = false;
    await sync.synchronize();
    expect(AppLocalizations(const Locale('de'), sync.catalog).close, 'Changed');
    sync.dispose();
  });
  test('incomplete or incompatible saved snapshot triggers repair', () async {
    final bad = bundle();
    (bad['languages']['en']['messages'] as Map).remove(
      'crosschapp.common.close',
    );
    final store = Storage()
          ..value = jsonEncode({'release': 42, 'catalog': bad}),
        fetch = Download();
    final sync = TranslationSync(
      release: Release(42),
      storage: store,
      download: fetch,
    );
    await sync.start();
    expect(fetch.calls, 1);
    expect(store.writes, 1);
    sync.dispose();
  });
  test('whole package rejects missing keys, bad placeholders, bad locale and absent fallback', () {
    for (final failure in ['missing', 'parameter', 'locale', 'fallback']) {
      final data = bundle();
      switch (failure) {
        case 'missing':
          (data['languages']['en']['messages'] as Map).remove(
            'crosschapp.common.close',
          );
        case 'parameter':
          data['languages']['de']['messages']['crosschapp.account.signed_in_as'] =
              'Hello {wrong}';
        case 'locale':
          data['languages']['invalid!'] = data['languages']['en'];
        case 'fallback':
          data['fallback'] = 'fr';
      }
      expect(
        () => TranslationCatalog.parse(data),
        throwsA(anything),
        reason: failure,
      );
    }
  });
  test(
    'future languages, regional locales and exact-one plural stay usable',
    () {
      final data = bundle();
      data['languages']['ru'] = jsonDecode(jsonEncode(data['languages']['en']));
      data['languages']['ru']['native_name'] = 'Русский';
      data['languages']['de-AT'] = jsonDecode(
        jsonEncode(data['languages']['de']),
      );
      final catalog = TranslationCatalog.parse(data);
      expect(catalog.locales, contains(const Locale('ru')));
      expect(catalog.resolve(const Locale('de', 'AT')), 'de-AT');
      final ru = AppLocalizations(const Locale('ru'), catalog);
      expect(ru.nearbyCount(1), '1 nearby member');
      expect(ru.nearbyCount(21), '21 nearby members');
      expect(ru.signedInAs('{name}'), 'Signed in as {name}');
    },
  );
  test('HTTP download is anonymous, fixed-address, bounded and rejects truncation and redirects', () async {
    var mode = 'good';
    final fetch = HttpTranslationDownload(
      clientFactory: () => MockClient.streaming((request, body) async {
        expect(request.url, HttpTranslationDownload.address);
        expect(request.headers.containsKey('authorization'), false);
        expect(request.followRedirects, false);
        final bytes = utf8.encode(jsonEncode(bundle()));
        return http.StreamedResponse(
          Stream.fromIterable([bytes.sublist(0, 7), bytes.sublist(7)]),
          mode == 'redirect' ? 302 : 200,
          contentLength: mode == 'truncated'
              ? bytes.length + 1
              : mode == 'large'
              ? TranslationCatalog.maxBytes + 1
              : bytes.length,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    int progress = 0;
    await fetch.fetch((received, total) {
      progress = received;
    });
    expect(progress, greaterThan(100));
    for (final value in ['truncated', 'redirect', 'large']) {
      mode = value;
      await expectLater(fetch.fetch((_, _) {}), throwsA(anything));
    }
  });
  test('concurrent foreground attempts share one download and preserve previous catalog until commit', () async {
    final gate = Completer<String>(),
        store = Storage(),
        fetch = Download()..response = () => gate.future;
    final sync = TranslationSync(
      release: Release(42),
      storage: store,
      download: fetch,
    );
    final pending = sync.start();
    await Future<void>.delayed(Duration.zero);
    expect(sync.downloading, true);
    expect(sync.progress, .5);
    sync.foreground(true);
    await sync.synchronize();
    expect(fetch.calls, 1);
    expect(store.value, isNull);
    gate.complete(jsonEncode(bundle()));
    await pending;
    expect(store.writes, 1);
    sync.dispose();
  });
}
