import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/member_photo.dart';

import 'support/members_fixtures.dart';

Map<String, dynamic> delta({
  List<dynamic>? upserts,
  List<String> deleted = const [],
  int count = 2,
}) => syncJson(cursor: testCursor)
  ..['next_cursor'] = nextTestCursor
  ..['upserts'] = upserts ?? []
  ..['deleted_ids'] = deleted
  ..['count'] = count;

class ScriptProfiles extends FixtureProfiles {
  Future<MemberSyncResponse> Function(String?)? handler;
  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) {
    final handler = this.handler;
    if (handler == null) return super.sync(token, cursor: cursor);
    reads++;
    cursors.add(cursor);
    return handler(cursor);
  }
}

class FailingStore extends MemoryMemberStore {
  bool fail = false;
  @override
  Future<void> write(String value, List<String> photoKeys) async {
    if (fail) throw StateError('simulated disk failure');
    await super.write(value, photoKeys);
  }
}

void main() {
  test(
    'V2 transport uses only the opaque cursor and personal session',
    () async {
      final requests = <http.Request>[];
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode(syncJson(cursor: request.url.queryParameters['cursor'])),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      await api.sync(testSessionToken);
      await api.sync(testSessionToken, cursor: testCursor);
      expect(requests.first.url.query, isEmpty);
      expect(requests.last.url.queryParameters, {'cursor': testCursor});
      for (final request in requests) {
        expect(
          request.url,
          Uri.https(
            AppBaseProfileApi.host,
            AppBaseProfileApi.syncPath,
            request.url.hasQuery ? request.url.queryParameters : null,
          ),
        );
        expect(request.method, 'GET');
        expect(request.body, isEmpty);
        expect(request.headers['Authorization'], 'Bearer $testSessionToken');
        expect(request.headers['Cache-Control'], 'no-store');
        expect(request.followRedirects, isFalse);
      }
    },
  );

  test('V2 reset and ambiguous chapter errors remain distinct', () async {
    for (final (error, expected) in [
      ('sync_reset_required', ProfileFailure.resetRequired),
      ('chapter_selection_required', ProfileFailure.chapterSelection),
      ('unknown_error', ProfileFailure.invalidResponse),
    ]) {
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient(
          (_) async => http.Response(
            jsonEncode({'ok': false, 'error': error}),
            409,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      await expectLater(
        api.sync(testSessionToken, cursor: testCursor),
        throwsA(
          isA<ProfileException>().having((e) => e.failure, 'failure', expected),
        ),
      );
    }
  });

  test(
    'Full, delta and tombstones replace fields and preserve unchanged members',
    () {
      final full = MemberSyncResponse.fromJson(syncJson())
          .apply(null, accountId: '1001', requestedCursor: null);
      final row = (syncJson()['upserts'] as List).last as Map<String, dynamic>;
      row['phone'] = null;
      row['category'] = null;
      row['updated_at'] = '2026-12-14T08:01:00.000001Z';
      final changed = MemberSyncResponse.fromJson(
        delta(upserts: [row], deleted: ['synthetic-kim'], count: 1),
      ).apply(full, accountId: '1001', requestedCursor: testCursor);
      expect(changed.members.single.id, 'synthetic-alex');
      expect(changed.members.single.phone, isNull);
      expect(changed.members.single.category, isNull);
      expect(changed.cursor, nextTestCursor);
      final empty = MemberSyncResponse.fromJson(syncJson(cursor: testCursor))
          .apply(full, accountId: '1001', requestedCursor: testCursor);
      expect(
        empty.members.map((m) => m.id).toSet(),
        full.members.map((m) => m.id).toSet(),
      );
    },
  );

  test('Wrong account/cursor/chapter, count, duplicate IDs and overlapping removals rejected', () {
    final full = MemberSyncResponse.fromJson(syncJson())
        .apply(null, accountId: '1001', requestedCursor: null);
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (j) => j['account_id'] = '1002',
      (j) => j['from_cursor'] = nextTestCursor,
      (j) => j['chapter'] = {'id': '999', 'name': 'Other'},
      (j) => j['count'] = 99,
      (j) => j['deleted_ids'] = ['synthetic-kim', 'synthetic-kim'],
      (j) {
        j['upserts'] = [(syncJson()['upserts'] as List).first];
        j['deleted_ids'] = ['synthetic-kim'];
      },
      (j) => j['next_cursor'] = 'bad',
      (j) => j['upserts'] = [
        {'id': 'missing projection fields'},
      ],
    ]) {
      final json = delta();
      mutate(json);
      expect(
        () =>
            MemberSyncResponse.fromJson(json)
                .apply(full, accountId: '1001', requestedCursor: testCursor),
        throwsFormatException,
      );
    }
    final empty = syncJson()
      ..['count'] = 0
      ..['upserts'] = [];
    expect(
      MemberSyncResponse.fromJson(empty)
          .apply(null, accountId: '1001', requestedCursor: null)
          .members,
      isEmpty,
    );
  });

  test('Profiles, session and cursor survive a new controller offline without expiry', () async {
    final store = MemoryMemberStore();
    final first = MembersController(FixtureProfiles(), store: store);
    await first.login('account', 'password');
    first.dispose();
    expect(store.value, isNot(contains('password')));
    final api = FixtureProfiles()..readFailure = ProfileFailure.network;
    final restored = MembersController(api, store: store);
    await restored.restore();
    expect(restored.authenticated, isTrue);
    expect(restored.offline, isTrue);
    expect(restored.snapshot!.members, hasLength(2));
    expect(restored.snapshot!.cursor, testCursor);
    expect(api.cursors, [testCursor]);
    expect(restored.lastSyncAt, isNotNull);
    restored.dispose();
  });

  test('Delta is persisted atomically and reused after restart', () async {
    final store = MemoryMemberStore();
    final api = ScriptProfiles();
    final controller = MembersController(api, store: store);
    await controller.login('account', 'password');
    api.handler = (_) async => MemberSyncResponse.fromJson(
      delta(deleted: ['synthetic-kim'], count: 1),
    );
    await controller.refresh();
    controller.dispose();
    final offline = FixtureProfiles()..readFailure = ProfileFailure.unavailable;
    final restored = MembersController(offline, store: store);
    await restored.restore();
    expect(restored.snapshot!.cursor, nextTestCursor);
    expect(restored.snapshot!.members.single.id, 'synthetic-alex');
    expect(offline.cursors, [nextTestCursor]);
    restored.dispose();
  });

  test(
    '403, 401 and ambiguous chapters remove stored profiles and photos',
    () async {
      for (final failure in [
        ProfileFailure.forbidden,
        ProfileFailure.expired,
        ProfileFailure.chapterSelection,
      ]) {
        final store = MemoryMemberStore();
        final api = FixtureProfiles();
        final controller = MembersController(api, store: store);
        await controller.login('a', 'p');
        api.readFailure = failure;
        await controller.refresh();
        expect(controller.snapshot, isNull);
        expect(store.photos, isEmpty);
        expect(controller.authenticated, failure != ProfileFailure.expired);
        if (failure == ProfileFailure.expired) {
          expect(store.value, isNull);
        } else {
          expect(jsonDecode(store.value!)['snapshot'], isNull);
        }
        controller.dispose();
      }
    },
  );

  test('Expired cursor discards old cache before bounded full retry', () async {
    final api = ScriptProfiles();
    final store = MemoryMemberStore();
    final controller = MembersController(api, store: store);
    await controller.login('a', 'p');
    api.handler = (cursor) async {
      if (cursor != null) {
        throw const ProfileException(ProfileFailure.resetRequired);
      }
      expect(controller.snapshot, isNull);
      expect(jsonDecode(store.value!)['snapshot'], isNull);
      throw const ProfileException(ProfileFailure.network);
    };
    await controller.refresh();
    expect(controller.snapshot, isNull);
    expect(api.cursors, [null, testCursor, null]);
    controller.dispose();
  });

  test('Chapter reset takes a full new chapter; replay and foreign responses cannot overwrite it', () async {
    final api = ScriptProfiles();
    final controller = MembersController(api);
    await controller.login('a', 'p');
    api.handler = (cursor) async {
      if (cursor != null) {
        throw const ProfileException(ProfileFailure.resetRequired);
      }
      final json = syncJson()
        ..['chapter'] = {'id': '777', 'name': 'New chapter'};
      return MemberSyncResponse.fromJson(json);
    };
    await controller.refresh();
    expect(controller.snapshot!.chapterId, '777');
    api.handler = (_) async => MemberSyncResponse.fromJson(delta());
    await controller.refresh();
    expect(controller.snapshot!.chapterId, '777');
    expect(controller.error, ProfileFailure.invalidResponse);
    controller.dispose();
  });

  test('Disk failure never advances cursor or restores a revoked projection on restart', () async {
    final api = ScriptProfiles();
    final store = FailingStore();
    final controller = MembersController(api, store: store);
    await controller.login('a', 'p');
    api.handler = (_) async => MemberSyncResponse.fromJson(
      delta(deleted: ['synthetic-kim'], count: 1),
    );
    store.fail = true;
    await controller.refresh();
    expect(controller.snapshot, isNull);
    expect(store.value, isNull);
    expect(controller.error, ProfileFailure.storage);
    controller.dispose();
  });

  test('Late sync and photo cannot restore data after logout', () async {
    final api = ScriptProfiles();
    final store = MemoryMemberStore();
    final controller = MembersController(api, store: store);
    await controller.login('a', 'p');
    final pending = Completer<MemberSyncResponse>();
    api.handler = (_) => pending.future;
    final refresh = controller.refresh();
    await controller.logout();
    pending.complete(MemberSyncResponse.fromJson(delta()));
    await refresh;
    expect(store.value, isNull);
    expect(controller.authenticated, isFalse);
    controller.dispose();
  });

  test('Retry-After blocks repeated manual sync calls', () async {
    final api = ScriptProfiles();
    final controller = MembersController(api);
    await controller.login('a', 'p');
    api.handler = (_) async => throw const ProfileException(
      ProfileFailure.rateLimited,
      retryAfter: Duration(seconds: 60),
    );
    await controller.refresh();
    final reads = api.reads;
    await controller.refresh();
    expect(api.reads, reads);
    expect(controller.snapshot, isNotNull);
    controller.dispose();
  });

  test('Same photo URL is downloaded again when updated_at changes; unchanged photos work offline', () async {
    final api = ScriptProfiles();
    final store = MemoryMemberStore();
    var downloads = 0;
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    api.handler = (cursor) async {
      final json = syncJson(cursor: cursor);
      if (cursor != null) {
        json['upserts'] = [(syncJson()['upserts'] as List).first];
        json['next_cursor'] = nextTestCursor;
      }
      for (final row in json['upserts'] as List) {
        row['photo_url'] = 'https://example.org/photo';
        if (cursor != null) row['updated_at'] = '2026-12-14T09:00:00.000001Z';
      }
      return MemberSyncResponse.fromJson(json);
    };
    final loader = ProfilePhotoLoader(
      clientFactory: () => MockClient((_) async {
        downloads++;
        return http.Response.bytes(png, 200);
      }),
    );
    final controller = MembersController(
      api,
      store: store,
      photoLoader: loader,
    );
    await controller.login('a', 'p');
    for (final member in controller.snapshot!.members) {
      await controller.loadPhoto(member);
    }
    expect(downloads, 2);
    await controller.refresh();
    for (final member in controller.snapshot!.members) {
      await controller.loadPhoto(member);
    }
    expect(downloads, 3);
    expect(store.photos, hasLength(2));
    controller.dispose();
    final offlineApi = FixtureProfiles()..readFailure = ProfileFailure.network;
    final restored = MembersController(
      offlineApi,
      store: store,
      photoLoader: loader,
    );
    await restored.restore();
    for (final member in restored.snapshot!.members) {
      expect(await restored.loadPhoto(member), png);
    }
    expect(downloads, 3);
    await restored.logout();
    expect(store.photos, isEmpty);
    restored.dispose();
  });

  test(
    'A delayed photo is discarded after profile deletion or logout',
    () async {
      final pending = Completer<http.Response>();
      final api = ScriptProfiles();
      final store = MemoryMemberStore();
      api.handler = (_) async {
        final j = syncJson();
        j['upserts'][0]['photo_url'] = 'https://example.org/photo';
        return MemberSyncResponse.fromJson(j);
      };
      final loader = ProfilePhotoLoader(
        clientFactory: () => MockClient((_) => pending.future),
      );
      final controller = MembersController(
        api,
        store: store,
        photoLoader: loader,
      );
      await controller.login('a', 'p');
      final request = controller.loadPhoto(
        controller.snapshot!.members.firstWhere((m) => m.photoUrl != null),
      );
      await controller.logout();
      pending.complete(http.Response.bytes([0xff, 0xd8, 0xff, 0xe0], 200));
      expect(await request, isNull);
      expect(store.photos, isEmpty);
      controller.dispose();
    },
  );
}
