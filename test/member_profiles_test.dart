import 'dart:async';
import 'dart:convert';

import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/members_fixtures.dart';

Matcher failure(ProfileFailure value) =>
    isA<ProfileException>().having((error) => error.failure, 'failure', value);

void main() {
  test(
    'Projection preserves Unicode, leading postal zero and optional fields',
    () {
      final snapshot = MemberSnapshot.fromJson(
        profileJson(),
        chapterId: '44628',
      );
      expect(snapshot.sourceState, 'stale');
      expect(snapshot.checkedAt, DateTime.utc(2026, 12, 4, 16, 36, 35));
      expect(snapshot.members.first.address, 'Musterweg 1\n01234 Musterort');
      expect(snapshot.members.first.phone, isNull);
      expect(snapshot.members.last.description, 'Beratung & Gestaltung');
      expect(snapshot.members.last.matches('GESTALTUNG'), isTrue);
    },
  );

  test(
    'Wrong chapter, duplicate IDs, wrong counts and invalid schema rejected',
    () {
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (j) => j['chapter']['id'] = '999',
        (j) => j['members'][1]['id'] = j['members'][0]['id'],
        (j) => j['count'] = 1,
        (j) => j['schema_version'] = 2,
        (j) => j['members'][0]['full_name'] = '',
        (j) => j['membership_checked_at'] = 'not-a-date',
        (j) => j['source_state'] = 'unavailable',
        (j) {
          j['source_state'] = 'ready';
          j['membership_complete'] = false;
        },
      ]) {
        final json = profileJson();
        mutate(json);
        expect(
          () => MemberSnapshot.fromJson(json, chapterId: '44628'),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'Confirmed empty allowed; incomplete empty is never an empty directory',
    () {
      final json = profileJson()
        ..['members'] = []
        ..['count'] = 0;
      expect(
        MemberSnapshot.fromJson(json, chapterId: '44628').members,
        isEmpty,
      );
      json['membership_complete'] = false;
      expect(
        () => MemberSnapshot.fromJson(json, chapterId: '44628'),
        throwsFormatException,
      );
    },
  );

  test('Unsafe profile URLs are omitted without network requests', () {
    final json = profileJson();
    json['members'][0]['website_url'] = 'javascript:alert(1)';
    json['members'][0]['profile_url'] = 'https://password@other.example/';
    final member = MemberSnapshot.fromJson(
      json,
      chapterId: '44628',
    ).members.first;
    expect(member.website, isNull);
    expect(member.profileUrl, isNull);
  });

  test(
    'Login, personal Bearer and logout use fixed HTTPS AppBase routes',
    () async {
      final requests = <http.Request>[];
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient((r) async {
          requests.add(r);
          expect(r.url.scheme, 'https');
          expect(r.url.host, 'it.roederstein.de');
          expect(r.followRedirects, isFalse);
          expect(r.headers['Cache-Control'], 'no-store');
          final json = r.method == 'DELETE'
              ? {'ok': true}
              : switch (r.url.path) {
                  '/api/bni-app/v1/session/login' ||
                  '/api/bni-app/v1/session' => {
                    'ok': true,
                    'token': testSessionToken,
                    'user': {
                      'id': '1001',
                      'firstName': 'Test',
                      'lastName': 'Konto',
                      'active': true,
                      'emailVerified': true,
                    },
                  },
                  '/api/bni-app/v1/session/logout' => {'ok': true},
                  _ => profileJson(),
                };
          return http.Response(
            jsonEncode(json),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'cache-control': 'private, no-store',
            },
          );
        }),
      );
      final session = await api.login(' testkonto ', ' exact password ');
      expect(jsonDecode(requests.first.body), {
        'identifier': 'testkonto',
        'password': ' exact password ',
        'client_nonce': isA<String>().having((v) => v.length, 'length', 43),
      });
      expect(requests.first.headers['Authorization'], isNull);
      expect(session.name, 'Test Konto');
      expect((await api.members(session.token)).members, hasLength(2));
      expect(requests[1].url.path, AppBaseProfileApi.memberPath);
      expect(requests[1].url.queryParameters, {'chapter_id': '44628'});
      expect(requests[1].headers['Authorization'], 'Bearer $testSessionToken');
      await api.logout(session.token);
      expect(requests.last.method, 'DELETE');
      expect(requests.last.url.path, AppBaseProfileApi.sessionPath);
    },
  );

  test('Status codes cannot become an empty successful list', () async {
    for (final (status, expected) in [
      (401, ProfileFailure.expired),
      (403, ProfileFailure.forbidden),
      (404, ProfileFailure.unavailable),
      (503, ProfileFailure.unavailable),
      (429, ProfileFailure.rateLimited),
      (302, ProfileFailure.invalidResponse),
      (500, ProfileFailure.invalidResponse),
    ]) {
      final api = AppBaseProfileApi(
        clientFactory: () =>
            MockClient((_) async => http.Response('{}', status)),
      );
      await expectLater(
        api.members(testSessionToken),
        throwsA(failure(expected)),
      );
    }
  });

  test(
    'Login distinguishes invalid, disabled and unverified accounts',
    () async {
      for (final (status, error, expected) in [
        (401, 'invalid_credentials', ProfileFailure.credentials),
        (403, 'account_disabled', ProfileFailure.disabled),
        (403, 'app_session_forbidden', ProfileFailure.disabled),
      ]) {
        final api = AppBaseProfileApi(
          clientFactory: () => MockClient(
            (_) async => http.Response(
              jsonEncode({'ok': false, 'error': error}),
              status,
              headers: {'content-type': 'application/json'},
            ),
          ),
        );
        await expectLater(
          api.login('test', 'test'),
          throwsA(failure(expected)),
        );
      }
    },
  );

  test('HTML, malformed JSON and oversized responses rejected', () async {
    for (final (body, contentType) in [
      ('<html>login</html>', 'text/html'),
      ('{', 'application/json'),
      ('[]', 'application/json'),
      (' ' * (2 * 1024 * 1024 + 1), 'application/json'),
    ]) {
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient(
          (_) async =>
              http.Response(body, 200, headers: {'content-type': contentType}),
        ),
      );
      await expectLater(
        api.members(testSessionToken),
        throwsA(failure(ProfileFailure.invalidResponse)),
      );
    }
  });

  test(
    'Transport errors are reported without exposing response or credentials',
    () async {
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient(
          (_) async => throw http.ClientException('sensitive technical detail'),
        ),
      );
      await expectLater(
        api.login('test', 'test'),
        throwsA(failure(ProfileFailure.network)),
      );
    },
  );

  test(
    'Refresh replaces projection; 401 clears both session and profiles',
    () async {
      final api = FixtureProfiles();
      final controller = MembersController(api);
      await controller.login('test', 'test');
      expect(controller.snapshot!.members, hasLength(2));
      api.readFailure = ProfileFailure.expired;
      await controller.refresh();
      expect(controller.snapshot, isNull);
      expect(controller.authenticated, isFalse);
      expect(controller.name, isNull);
      expect(controller.error, ProfileFailure.expired);
      controller.dispose();
    },
  );

  test('Denied refresh immediately removes earlier profile access', () async {
    final api = FixtureProfiles();
    final controller = MembersController(api);
    await controller.login('test', 'test');
    api.readFailure = ProfileFailure.forbidden;
    final refreshing = controller.refresh();
    expect(controller.snapshot, isNotNull);
    await refreshing;
    expect(controller.snapshot, isNull);
    expect(controller.error, ProfileFailure.forbidden);
    expect(controller.authenticated, isTrue);
    controller.dispose();
  });

  test('Local logout clears data even when server logout fails', () async {
    final api = FixtureProfiles()..logoutFailure = ProfileFailure.network;
    final controller = MembersController(api);
    await controller.login('test', 'test');
    final logout = controller.logout();
    expect(controller.authenticated, isFalse);
    expect(controller.snapshot, isNull);
    expect(controller.name, isNull);
    await logout;
    expect(api.logouts, 1);
    expect(controller.error, ProfileFailure.logout);
    controller.dispose();
  });

  test(
    'A profile response arriving after logout cannot restore access',
    () async {
      final api = PendingRead();
      final controller = MembersController(api);
      final login = controller.login('test', 'test');
      await Future<void>.delayed(Duration.zero);
      expect(controller.authenticated, isTrue);
      await controller.logout();
      api.result.complete(MemberSyncResponse.fromJson(syncJson()));
      await login;
      expect(controller.snapshot, isNull);
      expect(controller.authenticated, isFalse);
      controller.dispose();
    },
  );

  test(
    'Disposed login revokes a late session without notifying a dead UI',
    () async {
      final api = PendingLogin();
      final controller = MembersController(api);
      final login = controller.login('test', 'test');
      await Future<void>.delayed(Duration.zero);
      controller.dispose();
      api.result.complete(
        const AppBaseSession(testSessionToken, 'Test', accountId: '1001'),
      );
      await login;
      expect(api.logouts, 1);
      expect(api.reads, 0);
      expect(controller.authenticated, isFalse);
    },
  );
}

class PendingRead extends FixtureProfiles {
  final result = Completer<MemberSyncResponse>();
  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) =>
      result.future;
}

class PendingLogin extends FixtureProfiles {
  final result = Completer<AppBaseSession>();
  @override
  Future<AppBaseSession> login(String identifier, String password) =>
      result.future;
}
