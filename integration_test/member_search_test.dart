import 'dart:convert';

import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/settings/member_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// Only synthetic local vault state; server channel stays off throughout.
// Run seed and restore as separate Android launches to test process recovery.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('BNI_SEARCH_PHASE');
  testWidgets(
    'Native search preferences and service process recovery: $phase',
    (tester) async {
      final service = AndroidMemberSearch(), vault = AndroidMemberStore();
      final stage = phase == 'cycle'
          ? await vault.read() == null
                ? 'seed'
                : 'restore'
          : phase;
      const account = 'synthetic-search-integration';
      const choices = SearchChoices(bluetooth: true);
      if (stage == 'seed') {
        expect(
          await vault.read(),
          isNull,
          reason: 'Use only the anonymous test emulator',
        );
        await vault.write(
          jsonEncode({
            'version': 1,
            'server': 'https://it.roederstein.de',
            'session': {
              'account_id': account,
              'token': 'a' * 64,
              'name': 'Synthetic integration',
            },
          }),
          [],
        );
        await service.save(account, choices);
      } else {
        expect(stage, 'restore');
        expect((await service.load(account)).bluetooth, isTrue);
        expect((await service.load('synthetic-other-account')).any, isFalse);
      }
      Map<Object?, Object?> state = {};
      for (var i = 0; i < 15; i++) {
        state = await service.reconcile();
        if (state['running'] == true) break;
        await tester.pump(const Duration(seconds: 1));
      }
      expect(state['running'], isTrue);
      expect(state['serverRunning'], isFalse);
      expect(state['lastPublishNanos'], 0);
      expect(state['lastSearchNanos'], 0);
      if (stage == 'seed') return;
      try {
        await service.save(account, const SearchChoices());
        for (var i = 0; i < 10; i++) {
          state = await service.reconcile();
          if (state['running'] == false) break;
          await tester.pump(const Duration(seconds: 1));
        }
        expect(state['running'], isFalse);
        await service.save(account, choices);
        await vault.clear();
        await tester.pump(const Duration(seconds: 1));
        state = await service.reconcile();
        expect(state['running'], isFalse);
        expect(state['peers'], isEmpty);
        expect(
          (await service.load(account)).bluetooth,
          isTrue,
          reason: 'Logging out stops runtime, while saved choices remain account-bound',
        );
      } finally {
        await vault.clear();
      }
    },
    skip: phase.isEmpty,
  );
}
