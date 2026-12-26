import 'package:bni_app/encounters/encounter_controller.dart';
import 'package:bni_app/encounters/encounter_store.dart';
import 'package:bni_app/encounters/encounters_page.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/chapter_directory_controller.dart';
import 'package:bni_app/members/member_directory_widgets.dart';
import 'package:bni_app/nearby/nearby_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chapter_directory_test.dart';
import 'support/nearby_fixtures.dart';

Map<String, dynamic> person(
  String id, {
  String? peer,
  String name = 'Synthetische Person',
}) => {
  'memberId': id,
  'peerId': peer ?? id,
  'name': name,
  'chapterId': foreignChapter,
  'chapterName': 'Synthetisches Chapter',
};
Map<String, dynamic> entry(Map<String, dynamic> state) =>
    (state['entries'] as Map).values.single as Map<String, dynamic>;
Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.value();
  }
}

void main() {
  test('Configuration is bounded and keeps ten days by default', () async {
    final c = await EncounterConfig.load();
    expect(c.retentionDays, 10);
    expect(c.absenceMinutes, 10);
    expect(
      () => EncounterConfig.fromJson({'retention_days': 0}),
      throwsFormatException,
    );
  });
  test('Continuous presence, multiple channels and restart do not add unread meetings', () async {
    var now = DateTime(2026, 12, 26, 12);
    final store = MemoryEncounterStore(clock: () => now);
    await store.command('one', 'configure', {
      ...const EncounterConfig().toJson(),
      'enabled': true,
    });
    final p = person('a' * 64);
    var s = await store.command('one', 'observe', {
      'people': [p, p],
    });
    final first = entry(s)['metAt'];
    s = await store.command('one', 'ack', {
      'entries': [entry(s)],
    });
    for (var i = 0; i < 40; i++) {
      now = now.add(const Duration(minutes: 1));
      s = await store.command('one', 'observe', {
        'people': [p],
      });
      expect(entry(s)['metAt'], first);
      expect(entry(s)['seenAt'], first);
    }
    s = await store.command('one', 'read');
    expect((s['entries'] as Map).length, 1);
    now = now.add(const Duration(minutes: 10));
    s = await store.command('one', 'observe', {
      'people': [p],
    });
    expect(entry(s)['metAt'], isNot(first));
    expect(entry(s)['seenAt'], first);
    final latest = entry(s)['metAt'];
    // An old open-page acknowledgement cannot consume a newer encounter.
    s = await store.command('one', 'ack', {
      'entries': [
        {'key': entry(s)['key'], 'metAt': first},
      ],
    });
    expect(entry(s)['metAt'], latest);
    expect(entry(s)['seenAt'], first);
  });
  test('Canonical identity joins channels and chapter changes; retention, capacity and account isolation apply', () async {
    var now = DateTime(2026, 12, 26);
    final store = MemoryEncounterStore(clock: () => now);
    await store.command('one', 'configure', {
      ...const EncounterConfig(maximumPeople: 2).toJson(),
      'enabled': true,
    });
    await store.command('one', 'observe', {
      'people': [person('a' * 64)],
    });
    now = now.add(const Duration(minutes: 20));
    var s = await store.command('one', 'observe', {
      'people': [
        {...person('a' * 64, peer: 'b' * 64), 'chapterId': '67890'},
      ],
    });
    expect((s['entries'] as Map).length, 1);
    await store.command('one', 'observe', {
      'people': [person('c' * 64)],
    });
    now = now.add(const Duration(minutes: 1));
    s = await store.command('one', 'observe', {
      'people': [person('d' * 64)],
    });
    expect((s['entries'] as Map).length, 2);
    now = now.add(const Duration(days: 11));
    expect((await store.command('one', 'read'))['entries'], isEmpty);
    await store.command('one', 'observe', {
      'people': [person('a' * 64)],
    });
    expect((await store.command('two', 'read'))['entries'], isEmpty);
    expect((await store.command('one', 'read'))['entries'], isEmpty);
  });
  test(
    'Grant revocation removes the history and its cached contact projection',
    () async {
      final store = MemoryEncounterStore();
      await store.command('one', 'configure', {
        ...const EncounterConfig().toJson(),
        'enabled': true,
      });
      await store.command('one', 'observe', {
        'people': [person('a' * 64)],
      });
      expect(
        (await store.command('one', 'configure', {
          ...const EncounterConfig().toJson(),
          'enabled': false,
        }))['entries'],
        isEmpty,
      );
      expect(
        (await store.command('one', 'observe', {
          'people': [person('a' * 64)],
        }))['entries'],
        isEmpty,
      );
    },
  );

  testWidgets(
    'Timeline uses chapter cards, date separators, oldest first, and acknowledges only observed entries',
    (tester) async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final clock = FakeNearbyClock();
      final directory = ChapterDirectoryController(
        owner,
        api,
        clock: clock,
        automaticPolling: false,
      );
      await directory.refresh();
      final nearby = NearbyController(
        FixtureNearbyApi(clock: clock),
        owner,
        monotonicClock: clock,
        startTimer: false,
      );
      var now = DateTime(2026, 12, 24, 12);
      final store = MemoryEncounterStore(clock: () => now);
      await store.command('1001', 'configure', {
        ...const EncounterConfig().toJson(),
        'enabled': true,
      });
      await store.command('1001', 'observe', {
        'people': [person('a' * 64, name: 'Ältere Begegnung')],
      });
      now = DateTime(2026, 12, 26, 12);
      await store.command('1001', 'observe', {
        'people': [person('b' * 64, name: 'Neueste Begegnung')],
      });
      final controller = EncounterController(
        owner,
        directory,
        nearby,
        api,
        store: store,
        config: Future.value(const EncounterConfig()),
        polling: false,
      );
      await settle();
      await controller.refresh();
      expect(controller.unreadCount, 2);
      expect(controller.entries.map((e) => e.name), [
        'Ältere Begegnung',
        'Neueste Begegnung',
      ]);
      addTearDown(controller.dispose);
      addTearDown(nearby.dispose);
      addTearDown(directory.dispose);
      addTearDown(owner.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: EncountersPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.unreadCount, 0);
      expect(find.byType(MemberGridSliver), findsNWidgets(2));
      expect(find.text('Neueste Begegnung'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('Unidentified discoveries are excluded, selection resolves only the matching canonical member', () async {
    final owner = await signedOwner();
    final api = FixtureDirectory();
    final mono = FakeNearbyClock();
    final directory = ChapterDirectoryController(
      owner,
      api,
      clock: mono,
      automaticPolling: false,
    );
    await directory.refresh();
    final nearby = NearbyController(
      FixtureNearbyApi(clock: mono),
      owner,
      monotonicClock: mono,
      startTimer: false,
    );
    final now = DateTime.now();
    nearby.updatePosition(
      DevicePosition(
        latitude: 50.95,
        longitude: 7.12,
        accuracy: 10,
        timestamp: now,
      ),
    );
    nearby.updateLocalPeers([
      {
        'peerId': 'b' * 64,
        'memberId': foreignMember,
        'name': 'Synthetisch',
        'chapterId': foreignChapter,
        'chapterName': 'Testchapter',
        'latitude': 50.95,
        'longitude': 7.12,
        'accuracy': 10,
        'observedAt': now.toUtc().toIso8601String(),
        'expiresNanos': mono.nowNanos! + 60000000000,
        'channels': ['lan'],
        'status': {'lan': 'authenticated'},
      },
    ], enabled: true);
    final store = MemoryEncounterStore();
    final controller = EncounterController(
      owner,
      directory,
      nearby,
      api,
      store: store,
      config: Future.value(const EncounterConfig()),
      polling: false,
    );
    await settle();
    await controller.refresh();
    expect(controller.entries.length, 1);
    expect(api.reads, isEmpty);
    final loaded = await controller.loadProfile(controller.entries.single);
    expect(loaded?.id, foreignMember);
    expect(api.reads, [foreignChapter]);
    final persisted = store.state.toString();
    expect(persisted, isNot(contains('latitude')));
    expect(persisted, isNot(contains('token')));
    api.allowed = false;
    await directory.refresh();
    await settle();
    expect(controller.available, isFalse);
    expect(store.state['entries'], isEmpty);
    controller.dispose();
    nearby.dispose();
    directory.dispose();
    owner.dispose();
  });
}
