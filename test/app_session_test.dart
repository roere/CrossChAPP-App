import 'dart:async';
import 'dart:convert';

import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'account_credentials_test.dart' show showAccount, submit;
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

const headers = {
  'content-type': 'application/json',
  'cache-control': 'private, no-store',
};
Map<String, dynamic> sessionUser() => {
  'id': '1001',
  'firstName': null,
  'lastName': 'Testkonto',
  'active': true,
  'emailVerified': true,
};
Map<String, dynamic> issued() => {
  'ok': true,
  'token': testSessionToken,
  'user': sessionUser(),
};
Map<String, dynamic> conflict() => {
  'ok': false,
  'error': 'app_session_conflict',
  'message': 'Synthetic message',
  'replacement_required': true,
  'login_attempt_id': 'synthetic_attempt',
  'expires_at': '2026-12-14T12:01:00.000000Z',
};
Matcher failed(ProfileFailure value) =>
    isA<ProfileException>().having((e) => e.failure, 'failure', value);
Future<AppLoginAttempt> getAttempt(AppBaseProfileApi api) async {
  try {
    await api.login('synthetic', 'password');
  } on AppLoginAttempt catch (a) {
    return a;
  }
  throw StateError('Expected conflict');
}

void main() {
  test('Dedicated session routes use minimal projection, random nonce and no content reads', () async {
    final requests = <http.Request>[];
    final api = AppBaseProfileApi(
      clientFactory: () => MockClient((r) async {
        requests.add(r);
        return http.Response(
          jsonEncode(
            r.method == 'POST'
                ? issued()
                : r.method == 'DELETE'
                ? {'ok': true}
                : {'ok': true, 'user': sessionUser()},
          ),
          200,
          headers: headers,
        );
      }),
    );
    final session = await api.login(' synthetic ', ' exact password ');
    expect(session.name, 'Testkonto');
    expect(requests, hasLength(1));
    final body = jsonDecode(requests.single.body);
    expect(body.keys.toSet(), {'identifier', 'password', 'client_nonce'});
    expect(body['identifier'], 'synthetic');
    expect(body['password'], ' exact password ');
    expect(base64Url.decode('${body['client_nonce']}='), hasLength(32));
    await api.currentSession(session.token);
    await api.logout(session.token);
    expect(requests.map((r) => r.method), ['POST', 'GET', 'DELETE']);
    expect(requests.map((r) => r.url.path), [
      '${AppBaseProfileApi.sessionPath}/login',
      AppBaseProfileApi.sessionPath,
      AppBaseProfileApi.sessionPath,
    ]);
    expect(requests[1].body, isEmpty);
    expect(requests[1].url.query, isEmpty);
    expect(requests.first.headers['Authorization'], isNull);
  });
  test('Conflict is inert until explicit confirm and reuses exactly the original nonce', () async {
    final clock = FakeNearbyClock(), requests = <http.Request>[];
    final api = AppBaseProfileApi(
      clock: clock,
      clientFactory: () => MockClient((r) async {
        requests.add(r);
        clock.advance(const Duration(seconds: 4));
        return http.Response(
          jsonEncode(r.url.path.endsWith('/login') ? conflict() : issued()),
          r.url.path.endsWith('/login') ? 409 : 200,
          headers: headers,
        );
      }),
    );
    final attempt = await getAttempt(api);
    expect(requests, hasLength(1));
    expect(attempt.deadline.nanos, 160000000000);
    final session = await api.confirmReplacement(attempt);
    expect(session.accountId, '1001');
    expect(requests, hasLength(2));
    expect(jsonDecode(requests.last.body), {
      'login_attempt_id': attempt.id,
      'client_nonce': jsonDecode(requests.first.body)['client_nonce'],
      'confirm_replacement': true,
    });
    await expectLater(
      api.confirmReplacement(attempt),
      throwsA(failed(ProfileFailure.replacementExpired)),
    );
    expect(requests, hasLength(2));
  });
  test(
    'Cancel, expiry, lost epoch and suspend do not send a confirmation',
    () async {
      for (final change in <void Function(AppLoginAttempt, FakeNearbyClock)>[
        (a, c) => a.cancel(),
        (a, c) => c.advance(const Duration(seconds: 60)),
        (a, c) => c.epoch = Object(),
        (a, c) => c.advance(const Duration(hours: 1)),
      ]) {
        final clock = FakeNearbyClock();
        var calls = 0;
        final api = AppBaseProfileApi(
          clock: clock,
          clientFactory: () => MockClient((r) async {
            calls++;
            return http.Response(jsonEncode(conflict()), 409, headers: headers);
          }),
        );
        final attempt = await getAttempt(api);
        change(attempt, clock);
        await expectLater(
          api.confirmReplacement(attempt),
          throwsA(failed(ProfileFailure.replacementExpired)),
        );
        expect(calls, 1);
      }
    },
  );
  test('Lost confirmation response is consumed once, with no automatic login or replay', () async {
    var calls = 0;
    final api = AppBaseProfileApi(
      clientFactory: () => MockClient((r) async {
        calls++;
        if (calls == 1) {
          return http.Response(jsonEncode(conflict()), 409, headers: headers);
        }
        throw http.ClientException('synthetic lost response');
      }),
    );
    final attempt = await getAttempt(api);
    await expectLater(
      api.confirmReplacement(attempt),
      throwsA(failed(ProfileFailure.network)),
    );
    await expectLater(
      api.confirmReplacement(attempt),
      throwsA(failed(ProfileFailure.replacementExpired)),
    );
    expect(calls, 2);
  });
  test(
    'Stale concurrent confirmation and expired attempts have distinct failures',
    () async {
      for (final code in [
        'app_session_conflict_changed',
        'app_login_attempt_expired',
      ]) {
        var calls = 0;
        final api = AppBaseProfileApi(
          clientFactory: () => MockClient((r) async {
            calls++;
            return http.Response(
              jsonEncode(
                calls == 1
                    ? conflict()
                    : {'ok': false, 'error': code, 'message': 'Synthetic'},
              ),
              409,
              headers: headers,
            );
          }),
        );
        final attempt = await getAttempt(api);
        await expectLater(
          api.confirmReplacement(attempt),
          throwsA(
            failed(
              code == 'app_session_conflict_changed'
                  ? ProfileFailure.replacementChanged
                  : ProfileFailure.replacementExpired,
            ),
          ),
        );
      }
    },
  );
  test('Unbound token status uses only the new session route and 401 purges local profiles', () async {
    final fixture = FixtureProfiles(),
        account = MembersController(FixtureProfiles());
    await account.login('synthetic', 'password');
    expect(account.snapshot, isNotNull);
    final api = AppBaseProfileApi(
      clientFactory: () => MockClient((r) async {
        expect(r.url.path, AppBaseProfileApi.sessionPath);
        return http.Response('', 401);
      }),
    );
    await expectLater(
      api.currentSession(testSessionToken),
      throwsA(failed(ProfileFailure.expired)),
    );
    await account.rejectSession(ProfileFailure.expired);
    expect(account.snapshot, isNull);
    expect(account.authenticated, isFalse);
    expect(fixture.logins, 0);
    account.dispose();
  });
  test(
    'Controller respects login Retry-After even on a manual retry',
    () async {
      final api = FixtureProfiles()..loginFailure = ProfileFailure.rateLimited;
      final controller = MembersController(api);
      await controller.login('a', 'p');
      await controller.login('a', 'p');
      expect(api.logins, 1);
      controller.dispose();
    },
  );
  testWidgets(
    'Cancel leaves old session untouched and stores no submitted password',
    (tester) async {
      final clock = FakeNearbyClock();
      final api = FixtureProfiles()
        ..loginAttempt = AppLoginAttempt(
          'synthetic',
          'nonce',
          clock.after(60),
          clock,
        );
      final controller = MembersController(api), store = MemoryLoginStore();
      await showAccount(tester, controller, store);
      await submit(tester, remember: true, settleAfter: false);
      expect(find.text('Gerät wechseln'), findsOneWidget);
      expect(controller.authenticated, isFalse);
      await tester.tap(find.byKey(const ValueKey('cancelReplacement')));
      await tester.pumpAndSettle();
      expect(api.confirmations, 0);
      expect(api.logouts, 0);
      expect(store.value, isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
  testWidgets(
    'Explicit confirmation signs in and only then saves opted-in credentials',
    (tester) async {
      final clock = FakeNearbyClock();
      final api = FixtureProfiles()
        ..loginAttempt = AppLoginAttempt(
          'synthetic',
          'nonce',
          clock.after(60),
          clock,
        );
      final controller = MembersController(api), store = MemoryLoginStore();
      await showAccount(tester, controller, store);
      await submit(tester, remember: true, settleAfter: false);
      expect(store.value, isNull);
      await tester.tap(find.byKey(const ValueKey('confirmReplacement')));
      await tester.pumpAndSettle();
      expect(api.confirmations, 1);
      expect(controller.authenticated, isTrue);
      expect(api.reads, 0);
      expect(store.value?.password, 'synthetic-password');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
  testWidgets(
    'Confirmation expires while displayed; English dialog is localized',
    (tester) async {
      final clock = FakeNearbyClock();
      final api = FixtureProfiles()
        ..loginAttempt = AppLoginAttempt(
          'synthetic',
          'nonce',
          clock.after(60),
          clock,
        );
      final controller = MembersController(api), store = MemoryLoginStore();
      await showAccount(tester, controller, store, language: 'en');
      await submit(tester, settleAfter: false);
      expect(find.text('Switch device'), findsOneWidget);
      clock.advance(const Duration(seconds: 60));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Switch device'), findsNothing);
      expect(api.confirmations, 0);
      expect(controller.authenticated, isFalse);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
  testWidgets(
    '10-second timeout cancels transport and never sends an automatic replacement',
    (tester) async {
      final requests = <http.Request>[];
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient((r) {
          requests.add(r);
          return Completer<http.Response>().future;
        }),
      );
      final result = expectLater(
        api.login('synthetic', 'password'),
        throwsA(failed(ProfileFailure.network)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      await result;
      expect(requests, hasLength(1));
    },
  );
}
