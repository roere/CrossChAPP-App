import 'dart:async';
import 'dart:convert';

import 'package:bni_app/branding/branding_sync.dart';
import 'package:bni_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/map_fixtures.dart';

class MemoryStorage implements BrandingStorage {
  String? value;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async {
    if (fail) throw StateError('fixture storage');
    value = next;
  }
}

class FixtureDownload implements BrandingDownload {
  int calls = 0;
  Object? failure;
  Completer<Map<String, dynamic>>? pending;
  Map<String, dynamic> value = {
    'schemaVersion': 1,
    'activeId': 'logo-3',
    'revision': 1,
  };
  @override
  Future<Map<String, dynamic>> fetch() async {
    calls++;
    if (failure != null) throw failure!;
    return pending == null ? value : pending!.future;
  }
}

void main() {
  testWidgets(
    'actual home header reacts to central selection at unchanged size',
    (tester) async {
      final download = FixtureDownload()
        ..pending = Completer<Map<String, dynamic>>();
      final sync = BrandingSync(storage: MemoryStorage(), download: download);
      await tester.pumpWidget(
        BniApp(
          brandingSync: sync,
          initialLocale: const Locale('de'),
          locationService: FixtureLocation(),
          mapTileProvider: FixtureTiles(),
          chapterSource: FixtureChapters(),
        ),
      );
      await tester.pumpAndSettle();
      Image header() =>
          tester.widget<Image>(find.byKey(const ValueKey('brandingLogo')));
      expect(
        (header().image as AssetImage).assetName,
        BrandingSync.assets['logo-2'],
      );
      expect(header().width, 76);
      expect(header().height, 52);
      download.pending!.complete(download.value);
      await tester.pumpAndSettle();
      expect(
        (header().image as AssetImage).assetName,
        BrandingSync.assets['logo-3'],
      );
      expect(header().width, 76);
      expect(header().height, 52);
      await tester.pumpWidget(const SizedBox());
      sync.dispose();
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'logo 2 is bundled default; one tiny selection changes the asset',
    () async {
      final storage = MemoryStorage(), download = FixtureDownload();
      final sync = BrandingSync(storage: storage, download: download);
      expect(sync.activeId, 'logo-2');
      await sync.start();
      expect(sync.activeId, 'logo-3');
      expect(sync.asset, contains('03_bni_alternate'));
      expect(jsonDecode(storage.value!)['activeId'], 'logo-3');
      sync.dispose();
    },
  );
  test(
    'cached selection survives restarts; foreground rechecks at most hourly',
    () async {
      final storage = MemoryStorage(), download = FixtureDownload();
      var now = DateTime.utc(2026, 12, 28, 12);
      final sync = BrandingSync(
        storage: storage,
        download: download,
        clock: () => now,
      );
      await sync.start();
      await sync.synchronize();
      sync.foreground(true);
      expect(download.calls, 1);
      final next = BrandingSync(
        storage: storage,
        download: download,
        clock: () => now,
      );
      await next.start();
      expect(next.activeId, 'logo-3');
      expect(download.calls, 1);
      now = now.add(const Duration(hours: 1));
      await next.synchronize();
      expect(download.calls, 2);
      sync.dispose();
      next.dispose();
    },
  );
  test(
    'invalid remote selection keeps cache and applies bounded retry',
    () async {
      final storage = MemoryStorage(), download = FixtureDownload();
      var now = DateTime.utc(2026, 12, 28, 12);
      storage.value = jsonEncode({
        'schemaVersion': 1,
        'activeId': 'logo-1',
        'nextCheck': 0,
      });
      download.value = {
        'schemaVersion': 1,
        'activeId': 'https://other.invalid/image',
        'revision': 1,
      };
      final sync = BrandingSync(
        storage: storage,
        download: download,
        clock: () => now,
      );
      await sync.start();
      expect(sync.activeId, 'logo-1');
      await sync.synchronize();
      expect(download.calls, 1);
      now = now.add(const Duration(minutes: 15));
      download.value['activeId'] = 'logo-2';
      await sync.synchronize();
      expect(download.calls, 2);
      expect(sync.activeId, 'logo-2');
      sync.dispose();
    },
  );
  test(
    'failed cache write never replaces the complete prior selection',
    () async {
      final storage = MemoryStorage()..fail = true;
      final sync = BrandingSync(storage: storage, download: FixtureDownload());
      await sync.start();
      expect(sync.activeId, 'logo-2');
      sync.dispose();
    },
  );
  test(
    'parallel lifecycle calls share a request and disposed state is untouched',
    () async {
      final download = FixtureDownload()
        ..pending = Completer<Map<String, dynamic>>();
      final storage = MemoryStorage();
      final sync = BrandingSync(storage: storage, download: download);
      final first = sync.start();
      await Future<void>.delayed(Duration.zero);
      sync.foreground(true);
      await sync.synchronize();
      expect(download.calls, 1);
      sync.dispose();
      download.pending!.complete(download.value);
      await first;
      expect(storage.value, isNull);
    },
  );
}
