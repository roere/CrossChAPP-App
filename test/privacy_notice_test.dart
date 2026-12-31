import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/account_page.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/privacy/privacy_notice.dart';
import 'package:bni_app/privacy/privacy_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

class RejectedPrivacy extends MemoryPrivacyService {
  @override
  Future<void> acknowledge(session, notice) async =>
      throw StateError('synthetic offline');
}

Future<void> account(
  WidgetTester tester,
  MembersController controller,
  PrivacyService privacy, {
  String language = 'de',
  LoginStore? loginStore,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: AccountPage(
        controller: controller,
        loginStore: loginStore ?? MemoryLoginStore(),
        privacyService: privacy,
        onOpenChapter: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> credentials(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('loginIdentifier')),
    'synthetic',
  );
  await tester.enterText(
    find.byKey(const ValueKey('loginPassword')),
    'synthetic-password',
  );
}

Future<void> agree(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('privacyAccept')));
  await tester.tap(find.byKey(const ValueKey('privacyAccept')));
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['de', 'en', 'es']) {
    testWidgets(
      '$language: required unchecked privacy row precedes remembered credentials and opens the complete notice',
      (tester) async {
        final api = FixtureProfiles();
        final controller = MembersController(api);
        addTearDown(controller.dispose);
        final privacy = MemoryPrivacyService();
        await account(tester, controller, privacy, language: language);
        final strings = AppLocalizations(Locale(language));
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('privacyAccept')),
              )
              .value,
          isFalse,
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('privacyAccept'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('rememberLogin'))).dy,
          ),
        );
        await credentials(tester);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(api.logins, 0);
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('login')))
              .onPressed,
          isNull,
        );
        await tester.ensureVisible(find.byKey(const ValueKey('privacyInfo')));
        await tester.tap(find.byKey(const ValueKey('privacyInfo')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacyNoticeDialog')),
          findsOneWidget,
        );
        expect(find.text(strings.privacyPolicyBody), findsOneWidget);
        expect(strings.privacyPolicyBody, contains('admin@roederstein.de'));
        expect(strings.privacyPolicyBody, contains(PrivacyNotice.policyId));
        expect(strings.privacyPolicyBody, contains('14'));
        expect(find.byKey(const ValueKey('privacyDialogAccept')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('closePrivacyNotice')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('privacyAccept')),
              )
              .value,
          isFalse,
        );
        expect(privacy.notices, isEmpty);
        await agree(tester);
        await tester.ensureVisible(find.byKey(const ValueKey('login')));
        await tester.tap(find.byKey(const ValueKey('login')));
        await tester.pumpAndSettle();
        expect(api.logins, 1);
        expect(controller.authenticated, isTrue);
        expect(privacy.notices['1001']!.language, language);
        expect(
          privacy.notices['1001']!.digest,
          PrivacyNotice.localized(strings).digest,
        );
        expect(
          privacy.betaChoices,
          isEmpty,
          reason: 'Notice acknowledgement does not opt into beta testing',
        );
        await controller.logout();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('privacyAccept')),
              )
              .value,
          isFalse,
        );
      },
    );
  }

  testWidgets(
    'A language change resets the pending checkbox instead of reusing agreement to another text',
    (tester) async {
      final controller = MembersController(FixtureProfiles());
      addTearDown(controller.dispose);
      final privacy = MemoryPrivacyService();
      await account(tester, controller, privacy);
      await agree(tester);
      await account(tester, controller, privacy, language: 'es');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('privacyAccept')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('login')))
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'Previously saved credentials never precheck privacy or bypass the login guard',
    (tester) async {
      final api = FixtureProfiles();
      final controller = MembersController(api);
      addTearDown(controller.dispose);
      final saved = MemoryLoginStore()
        ..value = const SavedLogin('synthetic', 'synthetic-password');
      await account(
        tester,
        controller,
        MemoryPrivacyService(),
        loginStore: saved,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('rememberLogin')),
            )
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('privacyAccept')),
            )
            .value,
        isFalse,
      );
      expect(api.logins, 0);
    },
  );

  testWidgets(
    'A failed acknowledgement revokes the issued session before member listeners can start',
    (tester) async {
      final api = FixtureProfiles();
      final controller = MembersController(api);
      addTearDown(controller.dispose);
      var activated = false;
      controller.addListener(() {
        activated |= controller.authenticated;
      });
      await account(tester, controller, RejectedPrivacy());
      await credentials(tester);
      await agree(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('login')));
      await tester.tap(find.byKey(const ValueKey('login')));
      await tester.pumpAndSettle();
      expect(controller.authenticated, isFalse);
      expect(activated, isFalse);
      expect(api.logouts, 1);
      expect(api.reads, 0);
      expect(
        find.text(AppLocalizations(const Locale('de')).privacySaveFailed),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'General acknowledgement dialog has an unchecked explicit confirmation and supports narrow large text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.7)),
              child: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () =>
                        showPrivacyNotice(context, acknowledgement: true),
                    child: const Text('fixture'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('fixture'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('privacyDialogAccept')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('confirmPrivacyNotice')),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('privacyDialogAccept')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('confirmPrivacyNotice')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('closePrivacyNotice')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('privacyNoticeDialog')), findsNothing);
    },
  );
}
