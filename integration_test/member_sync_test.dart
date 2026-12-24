import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/member_photo.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/login_store.dart';

import '../test/support/members_fixtures.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android vault restores session, cursor and photos offline and clears logout',
    (tester) async {
      final store = AndroidMemberStore();
      await store.clear();
      addTearDown(store.clear);
      var downloads = 0;
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final loader = ProfilePhotoLoader(
        clientFactory: () => MockClient((_) async {
          downloads++;
          return http.Response.bytes(png, 200);
        }),
      );
      // Seed through the native encrypted method channel; only synthetic data.
      final initial = MembersController(
        FixtureProfiles(),
        store: store,
        photoLoader: loader,
      );
      await initial.login('synthetic', 'never-saved-password');
      expect(initial.snapshot!.members.length, 2);
      final raw = jsonDecode((await store.read())!) as Map<String, dynamic>;
      raw['snapshot']['upserts'][0]['photo_url'] =
          'https://example.org/synthetic.png';
      final row = raw['snapshot']['upserts'][0];
      final photoKey = jsonEncode([
        'https://it.roederstein.de',
        '1001',
        '44628',
        row['id'],
        row['updated_at'],
        row['photo_url'],
      ]);
      await store.write(jsonEncode(raw), [photoKey]);
      await store.writePhoto(photoKey, png);
      initial.dispose();
      final offline = FixtureProfiles()..readFailure = ProfileFailure.network;
      final restored = MembersController(
        offline,
        store: AndroidMemberStore(),
        photoLoader: loader,
      );
      await restored.restore();
      expect(restored.authenticated, isTrue);
      expect(restored.offline, isTrue);
      expect(restored.snapshot!.cursor, testCursor);
      expect(restored.snapshot!.members.length, 2);
      expect(offline.cursors, [testCursor]);
      final member = restored.snapshot!.members.firstWhere(
        (m) => m.photoUrl != null,
      );
      expect(await restored.loadPhoto(member), png);
      expect(downloads, 0);
      expect((await store.read())!.contains('never-saved-password'), isFalse);
      await restored.logout();
      expect(await store.read(), isNull);
      expect(await store.readPhoto(photoKey), isNull);
      await store.writePhoto(photoKey, png);
      expect(await store.readPhoto(photoKey), isNull);
      restored.dispose();
    },
  );

  testWidgets(
    'Optional credentials use a separate native vault and explicit deletion',
    (tester) async {
      final login = AndroidLoginStore();
      final members = AndroidMemberStore();
      await login.clear();
      addTearDown(login.clear);
      expect(await login.read(), isNull);
      await login.save(
        const SavedLogin('synthetic-account', 'synthetic-password'),
      );
      await members.clear();
      final restored = await AndroidLoginStore().read();
      expect(restored?.identifier, 'synthetic-account');
      expect(restored?.password, 'synthetic-password');
      await login.clear();
      expect(await AndroidLoginStore().read(), isNull);
    },
  );
}
