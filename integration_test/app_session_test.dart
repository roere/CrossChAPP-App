import 'dart:convert';

import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/network/strict_json.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../test/account_credentials_test.dart' show showAccount, submit;
import '../test/support/members_fixtures.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android app-session client cancels then explicitly confirms; native vault contains no password or position',
    (tester) async {
      final requests = <http.Request>[];
      var attempts = 0;
      final api = AppBaseProfileApi(
        clientFactory: () => MockClient((r) async {
          requests.add(r);
          if (r.url.path.endsWith('/login')) {
            attempts++;
            return http.Response(
              jsonEncode({
                'ok': false,
                'error': 'app_session_conflict',
                'message': 'Synthetic conflict',
                'replacement_required': true,
                'login_attempt_id': 'synthetic_attempt_$attempts',
                'expires_at': wireUtc(
                  DateTime.now().toUtc().add(const Duration(seconds: 60)),
                ),
              }),
              409,
              headers: {
                'content-type': 'application/json',
                'cache-control': 'private, no-store',
              },
            );
          }
          return http.Response(
            jsonEncode(
              r.method == 'DELETE'
                  ? {'ok': true}
                  : {
                      'ok': true,
                      'token': testSessionToken,
                      'user': {
                        'id': '1001',
                        'firstName': 'Synthetic',
                        'lastName': 'Android',
                        'active': true,
                        'emailVerified': true,
                      },
                    },
            ),
            200,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'private, no-store',
            },
          );
        }),
      );
      final store = AndroidMemberStore();
      final credentials = AndroidLoginStore();
      await store.clear();
      await credentials.clear();
      addTearDown(store.clear);
      addTearDown(credentials.clear);
      final controller = MembersController(api, store: store);
      await showAccount(tester, controller, credentials);
      await submit(tester, settleAfter: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Gerät wechseln'), findsOneWidget);
      expect(await store.read(), isNull);
      await tester.tap(find.byKey(const ValueKey('cancelReplacement')));
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(controller.authenticated, isFalse);
      await submit(tester, settleAfter: false);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('confirmReplacement')));
      await tester.pumpAndSettle();
      expect(controller.authenticated, isTrue);
      expect(attempts, 2);
      expect(requests, hasLength(3));
      final first = jsonDecode(requests[0].body),
          second = jsonDecode(requests[1].body),
          confirm = jsonDecode(requests[2].body);
      expect(first['client_nonce'], isNot(second['client_nonce']));
      expect(confirm['client_nonce'], second['client_nonce']);
      expect(confirm['confirm_replacement'], isTrue);
      final stored = (await store.read())!;
      for (final forbidden in [
        'synthetic-password',
        'client_nonce',
        'login_attempt',
        'latitude',
        'longitude',
        'search_id',
      ]) {
        expect(stored.contains(forbidden), isFalse);
      }
      expect(await credentials.read(), isNull);
      await controller.logout();
      expect(await store.read(), isNull);
      expect(requests.last.method, 'DELETE');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
