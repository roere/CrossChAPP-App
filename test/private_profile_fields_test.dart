import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/local_connect/self_profile.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/network/personal_json.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/members/private_profile.dart';
import 'package:bni_app/members/private_profile_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

Map<String, dynamic> privateJson() => {
  'schema_version': 1,
  'fields': [
    {
      'key': 'email',
      'group': 'contact',
      'type': 'email',
      'label_key': 'crosschapp.profile.fields.email',
      'label': null,
      'value': 'contact@example.test',
    },
    {
      'key': 'birth_date',
      'group': 'personal',
      'type': 'date',
      'label_key': 'crosschapp.profile.fields.birth_date',
      'label': null,
      'value': '1980-02-03',
    },
    {
      'key': 'member_custom_abc',
      'group': 'additional',
      'type': 'text',
      'label_key': null,
      'label': 'Synthetic own note',
      'value': 'Owner-only note',
    },
  ],
};

void main() {
  test(
    'owner API negotiates complete fields while validating the public owner',
    () async {
      final public = MemberProfile(
        id: 'member-own',
        name: 'Kim Muster',
        category: 'Beratung',
        email: 'contact@example.test',
      ).toJson();
      final wire = {
        'ok': true,
        'schema_version': 1,
        'generated_at': '2026-12-26T00:00:00.000000Z',
        'account_id': '1001',
        'chapter': {'id': '44628', 'name': 'Example'},
        'profile': {
          'id': 'member-own',
          'full_name': 'Kim Muster',
          'company': null,
          'phone': null,
          'email': null,
          'website_url': null,
        },
        'public_profile': public,
        'private_profile': privateJson(),
      };
      final api = AppBaseSelfProfile(
        wire: PersonalJson(
          clientFactory: () => MockClient((request) async {
            expect(request.headers['X-CrossChAPP-Own-Profile'], '1');
            return http.Response(
              jsonEncode(wire),
              200,
              headers: {
                'content-type': 'application/json',
                'cache-control': 'private, no-store',
              },
            );
          }),
        ),
      );
      final own = await api.read(
        const AppBaseSession(
          'synthetic-token',
          'Kim Muster',
          accountId: '1001',
        ),
      );
      expect(own.publicProfile!.email, 'contact@example.test');
      expect(own.privateProfile!.fields.last.value, 'Owner-only note');
      public['id'] = 'another-person';
      await expectLater(
        api.read(
          const AppBaseSession(
            'synthetic-token',
            'Kim Muster',
            accountId: '1001',
          ),
        ),
        throwsA(isA<ProfileException>()),
      );
    },
  );
  test('contact email survives full sync, delta and offline serialization', () {
    final json = syncJson();
    (json['upserts'] as List).first['email'] = 'contact@example.test';
    final response = MemberSyncResponse.fromJson(json);
    final snapshot = response.apply(
      null,
      accountId: '1001',
      requestedCursor: null,
    );
    expect(
      snapshot.members.singleWhere((m) => m.id == 'synthetic-kim').email,
      'contact@example.test',
    );
    final restored = MemberSyncResponse.fromJson(storedSnapshot(snapshot))
        .apply(null, accountId: '1001', requestedCursor: null);
    expect(
      restored.members.singleWhere((m) => m.id == 'synthetic-kim').email,
      'contact@example.test',
    );
    expect(
      restored.members
          .singleWhere((m) => m.id == 'synthetic-kim')
          .matches('contact@example.test'),
      isTrue,
    );
    (json['upserts'] as List).first['email'] = false;
    expect(() => MemberSyncResponse.fromJson(json), throwsFormatException);
  });
  test(
    'private owner fields remain separate from public member and contact card',
    () {
      final private = PrivateProfile.fromJson(privateJson());
      final public = MemberProfile(
        id: 'synthetic-kim',
        name: 'Kim Muster',
        category: 'Beratung',
        email: 'contact@example.test',
      );
      final own = SelfProfile(
        '1001',
        'synthetic-kim',
        const LocalCard(name: 'Kim Muster', chapter: 'Example'),
        chapterId: '44628',
        publicProfile: public,
        privateProfile: private,
      );
      final restored = SelfProfile.fromStored(
        jsonDecode(jsonEncode(own.toStored())) as Map<String, dynamic>,
        '1001',
      );
      expect(restored.privateProfile!.fields.last.value, 'Owner-only note');
      expect(restored.publicProfile!.email, 'contact@example.test');
      expect(restored.publicProfile!.category, 'Beratung');
      final shared = jsonEncode(restored.publicProfile!.toJson());
      expect(shared, isNot(contains('1980-02-03')));
      expect(shared, isNot(contains('Owner-only note')));
      expect(restored.card.encode(), isNot(contains('1980-02-03')));
      expect(
        () => SelfProfile.fromStored(own.toStored(), '1002'),
        throwsFormatException,
      );
    },
  );
  test(
    'private profile rejects unknown envelope fields and duplicate values',
    () {
      expect(
        () => PrivateProfile.fromJson({
          ...privateJson(),
          'password_hash': 'not-a-profile-field',
        }),
        throwsFormatException,
      );
      final duplicate = privateJson();
      (duplicate['fields'] as List).add((duplicate['fields'] as List).first);
      expect(() => PrivateProfile.fromJson(duplicate), throwsFormatException);
    },
  );
  test('private long text survives storage and enforces the value bound', () {
    final json = privateJson();
    final field = (json['fields'] as List).last as Map<String, dynamic>;
    field['value'] = 'x' * 65536;
    final profile = PrivateProfile.fromJson(json);
    expect(
      PrivateProfile.fromJson(profile.toJson()).fields.last.value,
      field['value'],
    );
    field['value'] = 'x' * 65537;
    expect(() => PrivateProfile.fromJson(json), throwsFormatException);
  });
  for (final language in ['de', 'en', 'es']) {
    testWidgets(
      'private owner fields are grouped and translated in $language',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: SingleChildScrollView(
                child: PrivateProfileView(
                  profile: PrivateProfile.fromJson(privateJson()),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('contact@example.test'), findsOneWidget);
        expect(find.text('1980-02-03'), findsOneWidget);
        expect(find.text('Synthetic own note'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
