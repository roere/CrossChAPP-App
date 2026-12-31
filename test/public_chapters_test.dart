import 'package:bni_app/privacy/privacy_service.dart';

import 'dart:async';
import 'dart:convert';

import 'package:bni_app/main.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/map/public_chapters.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'members_page_test.dart' show signIn, signOut;
import 'support/nearby_fixtures.dart';
import 'support/map_fixtures.dart';
import 'support/members_fixtures.dart';

Matcher chapterFailure(ChapterFailure expected) => isA<ChapterException>()
    .having((error) => error.failure, 'failure', expected);

void main() {
  test(
    'Public GET contains no credentials, query, body or redirects',
    () async {
      final source = PublicChapterSource(
        clientFactory: () => MockClient((r) async {
          expect(
            r.url.toString(),
            'https://it.roederstein.de/api/plugins/bni-connector/public/v1/chapter-meetings',
          );
          expect(r.method, 'GET');
          expect(r.url.query, isEmpty);
          expect(r.bodyBytes, isEmpty);
          expect(
            r.headers.keys.map((key) => key.toLowerCase()),
            isNot(contains(anyOf('authorization', 'cookie', 'x-api-key'))),
          );
          expect(r.followRedirects, isFalse);
          return http.Response(
            jsonEncode(chapterJson()),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      expect((await source.load()).chapters, isEmpty);
    },
  );

  test(
    'HTTP failures, redirects and malformed JSON cannot become map success',
    () async {
      for (final (status, body, type, expected) in [
        (503, '{}', 'application/json', ChapterFailure.unavailable),
        (404, '{}', 'application/json', ChapterFailure.unavailable),
        (401, '{}', 'application/json', ChapterFailure.invalidResponse),
        (302, '{}', 'application/json', ChapterFailure.invalidResponse),
        (200, '{}', 'application/json', ChapterFailure.invalidResponse),
        (200, '[]', 'application/json', ChapterFailure.invalidResponse),
        (200, 'broken', 'application/json', ChapterFailure.invalidResponse),
        (200, '{}', 'text/html', ChapterFailure.invalidResponse),
      ]) {
        final source = PublicChapterSource(
          clientFactory: () => MockClient(
            (_) async =>
                http.Response(body, status, headers: {'content-type': type}),
          ),
        );
        await expectLater(source.load(), throwsA(chapterFailure(expected)));
      }
    },
  );

  test('Declared and streamed responses are bounded to 2 MiB', () async {
    for (final declared in [true, false]) {
      final source = PublicChapterSource(
        clientFactory: () => MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.value(List.filled(2 * 1024 * 1024 + 1, 32)),
            200,
            contentLength: declared ? 2 * 1024 * 1024 + 1 : null,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      await expectLater(
        source.load(),
        throwsA(chapterFailure(ChapterFailure.invalidResponse)),
      );
    }
  });

  test('Transport errors are reported as network failures', () async {
    final source = PublicChapterSource(
      clientFactory: () => MockClient(
        (_) async => throw http.ClientException('synthetic offline'),
      ),
    );
    await expectLater(
      source.load(),
      throwsA(chapterFailure(ChapterFailure.network)),
    );
  });

  test('429 Retry-After blocks even manual retry until the deadline', () async {
    var now = DateTime.utc(2026, 12, 13);
    var requests = 0;
    final source = PublicChapterSource(
      clientFactory: () => MockClient((_) async {
        requests++;
        return http.Response('{}', 429, headers: {'retry-after': '90'});
      }),
    );
    final controller = ChaptersController(source, now: () => now);
    await controller.refresh();
    expect(controller.error, ChapterFailure.rateLimited);
    now = now.add(const Duration(seconds: 89));
    await controller.refresh(force: true);
    expect(requests, 1);
    now = now.add(const Duration(seconds: 1));
    await controller.refresh(force: true);
    expect(requests, 2);
    controller.dispose();
  });

  test(
    'Successful reads are throttled; failed refresh preserves public pins',
    () async {
      var now = DateTime.utc(2026, 12, 13);
      final source = FixtureChapters()..result = testChapters;
      final controller = ChaptersController(source, now: () => now);
      await controller.refresh();
      await controller.refresh();
      expect(source.reads, 1);
      now = now.add(const Duration(minutes: 15));
      source.failure = const ChapterException(ChapterFailure.network);
      await controller.refresh();
      expect(source.reads, 2);
      expect(controller.snapshot, testChapters);
      expect(controller.error, ChapterFailure.network);
      source.failure = null;
      await controller.refresh(force: true);
      expect(controller.error, isNull);
      controller.dispose();
    },
  );

  test('Disposal ignores a late public response', () async {
    final source = PendingPublicChapters();
    final controller = ChaptersController(source);
    final read = controller.refresh();
    controller.dispose();
    source.result.complete(testChapters);
    await read;
    expect(controller.snapshot, isNull);
  });

  testWidgets(
    'Public pins load before login and survive profile denial and logout',
    (tester) async {
      final source = FixtureChapters()..result = testChapters;
      final profiles = FixtureProfiles()
        ..readFailure = ProfileFailure.forbidden;
      await tester.pumpWidget(
        BniApp(
          initialLocale: const Locale('de'),
          chapterSource: source,
          profileApi: profiles,
          privacyService: MemoryPrivacyService(),
          memberStore: MemoryMemberStore(),
          loginStore: MemoryLoginStore(),
          nearbyApi: FixtureNearbyApi(),
          locationService: FixtureLocation(),
          mapTileProvider: FixtureTiles(),
        ),
      );
      await tester.pumpAndSettle();
      expect(source.reads, 1);
      expect(profiles.logins, 0);
      expect(profiles.reads, 0);
      expect(find.byKey(const ValueKey('chapterStatus')), findsNothing);
      expect(find.byTooltip('Chapter: Beispielchapter'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('accountMenu')));
      await tester.pumpAndSettle();
      await signIn(tester);
      expect(find.textContaining('keine Lesefreigabe'), findsOneWidget);
      await signOut(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Chapter: Beispielchapter'), findsOneWidget);
      await tester.tap(find.byTooltip('Chapter: Beispielchapter'));
      await tester.pumpAndSettle();
      expect(find.text('Beispielhotel'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Anonymous error can be retried without opening login', (
    tester,
  ) async {
    final source = FixtureChapters()
      ..failure = const ChapterException(ChapterFailure.network);
    await tester.pumpWidget(
      BniApp(
        initialLocale: const Locale('de'),
        chapterSource: source,
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Chapter konnten nicht aktualisiert'),
      findsOneWidget,
    );
    source.failure = null;
    source.result = testChapters;
    await tester.tap(find.text('Erneut versuchen').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Chapter: Beispielchapter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class PendingPublicChapters implements ChapterSource {
  final result = Completer<ChapterMeetingSnapshot>();
  @override
  Future<ChapterMeetingSnapshot> load() => result.future;
}
