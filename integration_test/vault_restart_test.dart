import 'dart:convert';

import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/members_fixtures.dart';

// Two separate Android app launches verify that native state survives process death.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('BNI_VAULT_PHASE');
  testWidgets('Native vault process restart: $phase', (tester) async {
    final members = AndroidMemberStore();
    final login = AndroidLoginStore();
    if (phase == 'seed') {
      await members.clear();
      await login.clear();
      final controller = MembersController(FixtureProfiles(), store: members);
      await controller.login('synthetic-account', 'never-saved-by-session');
      final raw = jsonDecode((await members.read())!) as Map<String, dynamic>;
      final row = raw['snapshot']['upserts'][0];
      row['photo_url'] = 'https://example.org/synthetic.png';
      final photoKey = jsonEncode([
        'https://it.roederstein.de',
        '1001',
        '44628',
        row['id'],
        row['updated_at'],
        row['photo_url'],
      ]);
      await members.write(jsonEncode(raw), [photoKey]);
      await members.writePhoto(
        photoKey,
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
      await login.save(
        const SavedLogin('synthetic-account', 'synthetic-saved-password'),
      );
      controller.dispose();
      expect(await members.read(), isNotNull);
      return;
    }
    expect(phase, 'restore');
    try {
      final api = FixtureProfiles()..readFailure = ProfileFailure.network;
      final controller = MembersController(api, store: members);
      await controller.restore();
      expect(controller.authenticated, isTrue);
      expect(controller.offline, isTrue);
      expect(controller.snapshot!.members, hasLength(2));
      expect(api.cursors, [testCursor]);
      final photo = controller.snapshot!.members.firstWhere(
        (m) => m.photoUrl != null,
      );
      expect(await controller.loadPhoto(photo), isNotNull);
      final saved = await login.read();
      expect(saved?.identifier, 'synthetic-account');
      expect(saved?.password, 'synthetic-saved-password');
      await controller.logout();
      expect(await members.read(), isNull);
      expect((await login.read())?.identifier, 'synthetic-account');
      controller.dispose();
    } finally {
      await members.clear();
      await login.clear();
    }
    expect(await login.read(), isNull);
  }, skip: phase.isEmpty);
}
