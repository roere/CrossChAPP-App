import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/network/personal_json.dart';
import 'package:bni_app/privacy/privacy_notice.dart';
import 'package:bni_app/privacy/privacy_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = AppBaseSession(
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    'Synthetic',
    accountId: '1001',
  );
  const channel = MethodChannel('de.koenigsforst.bni_app/member_search');
  final platformWrites = <MethodCall>[];
  setUp(() {
    platformWrites.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          platformWrites.add(call);
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  for (final language in ['de', 'en', 'es']) {
    test(
      '$language: exact authenticated document receipt is persisted without credentials or beta opt-in',
      () async {
        final notice = PrivacyNotice.localized(
          AppLocalizations(Locale(language)),
        );
        final client = MockClient((request) async {
          expect(request.url.path, AppBasePrivacyService.path);
          expect(request.headers['authorization'], 'Bearer ${session.token}');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body, notice.decision('notice', true));
          return http.Response(
            jsonEncode({
              'ok': true,
              'receipt': {
                'account_id': '1001',
                ...body,
                'confirmed_at': '2026-12-31T08:00:00.000000Z',
              },
            }),
            200,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'private, no-store',
            },
          );
        });
        await AppBasePrivacyService(
          wire: PersonalJson(clientFactory: () => client),
        ).acknowledge(session, notice);
        expect(platformWrites.single.method, 'acknowledgePrivacy');
        expect((platformWrites.single.arguments as Map)['accountId'], '1001');
        expect(
          (platformWrites.single.arguments as Map)['receipt']['purpose'],
          'notice',
        );
      },
    );
  }
  for (final field in [
    'account_id',
    'policy_id',
    'document_sha256',
    'language',
    'purpose',
    'enabled',
    'confirmed_at',
  ]) {
    test(
      'A mismatching $field cannot become local permission to collect beta data',
      () async {
        final notice = PrivacyNotice.localized(
          AppLocalizations(const Locale('de')),
        );
        final client = MockClient(
          (_) async => http.Response(
            jsonEncode({
              'ok': true,
              'receipt': {
                'account_id': '1001',
                ...notice.decision('notice', true),
                'confirmed_at': '2026-12-31T08:00:00.000000Z',
                field: field == 'enabled' ? false : 'invalid',
              },
            }),
            200,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'private, no-store',
            },
          ),
        );
        await expectLater(
          AppBasePrivacyService(wire: PersonalJson(clientFactory: () => client))
              .acknowledge(session, notice),
          throwsA(isA<FormatException>()),
        );
        expect(platformWrites, isEmpty);
      },
    );
  }
  test('A rejected receipt response cannot be saved locally', () async {
    final client = MockClient(
      (_) async => http.Response(
        '{"ok":false}',
        409,
        headers: {
          'content-type': 'application/json',
          'cache-control': 'private, no-store',
        },
      ),
    );
    await expectLater(
      AppBasePrivacyService(wire: PersonalJson(clientFactory: () => client))
          .acknowledge(
            session,
            PrivacyNotice.localized(AppLocalizations(const Locale('de'))),
          ),
      throwsA(isA<ProfileException>()),
    );
    expect(platformWrites, isEmpty);
  });
}
