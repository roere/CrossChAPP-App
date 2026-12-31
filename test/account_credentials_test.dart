import 'package:bni_app/privacy/privacy_service.dart';
import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/account_page.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

class FailingLoginStore extends MemoryLoginStore {
  @override
  Future<void> save(SavedLogin login) async => throw StateError('disk error');
}

Future<void> showAccount(
  WidgetTester tester,
  MembersController controller,
  LoginStore store, {
  String language = 'de',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: AccountPage(
        controller: controller,
        loginStore: store,
        privacyService: MemoryPrivacyService(),
        onOpenChapter: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> submit(
  WidgetTester tester, {
  bool remember = false,
  bool settleAfter = true,
}) async {
  await tester.enterText(
    find.byKey(const ValueKey('loginIdentifier')),
    'synthetic',
  );
  await tester.enterText(
    find.byKey(const ValueKey('loginPassword')),
    'synthetic-password',
  );
  await tester.ensureVisible(find.byKey(const ValueKey('privacyAccept')));
  if (tester
          .widget<CheckboxListTile>(find.byKey(const ValueKey('privacyAccept')))
          .value !=
      true) {
    await tester.tap(find.byKey(const ValueKey('privacyAccept')));
  }
  await tester.pumpAndSettle();
  if (remember) {
    await tester.ensureVisible(find.byKey(const ValueKey('rememberLogin')));
    await tester.tap(find.byKey(const ValueKey('rememberLogin')));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(find.byKey(const ValueKey('login')));
  await tester.tap(find.byKey(const ValueKey('login')));
  if (settleAfter) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  testWidgets(
    'Credentials default off; checkbox is below the masked password',
    (tester) async {
      final controller = MembersController(FixtureProfiles());
      addTearDown(controller.dispose);
      final store = MemoryLoginStore();
      await showAccount(tester, controller, store);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('rememberLogin')),
            )
            .value,
        isFalse,
      );
      expect(find.text('Zugangsdaten speichern'), findsOneWidget);
      final password = find.byKey(const ValueKey('loginPassword'));
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: password,
                matching: find.byType(EditableText),
              ),
            )
            .obscureText,
        isTrue,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('rememberLogin'))).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(password).dy),
      );
      await submit(tester);
      expect(controller.authenticated, isTrue);
      expect(store.value, isNull);
    },
  );

  testWidgets(
    'Opted-in credentials survive logout and a new account page; unchecking deletes immediately',
    (tester) async {
      final controller = MembersController(FixtureProfiles());
      addTearDown(controller.dispose);
      final store = MemoryLoginStore();
      await showAccount(tester, controller, store);
      await submit(tester, remember: true);
      expect(store.value?.identifier, 'synthetic');
      expect(store.value?.password, 'synthetic-password');
      await controller.logout();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('loginPassword')))
            .controller!
            .text,
        'synthetic-password',
      );
      await tester.pumpWidget(const SizedBox());
      final next = MembersController(FixtureProfiles());
      addTearDown(next.dispose);
      await showAccount(tester, next, store);
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('loginIdentifier')),
            )
            .controller!
            .text,
        'synthetic',
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('rememberLogin')),
            )
            .value,
        isTrue,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('rememberLogin')));
      await tester.tap(find.byKey(const ValueKey('rememberLogin')));
      await tester.pumpAndSettle();
      expect(store.value, isNull);
      await submit(tester);
      expect(next.authenticated, isTrue);
      expect(store.value, isNull);
    },
  );

  testWidgets('A rejected login never saves the submitted password', (
    tester,
  ) async {
    final api = FixtureProfiles()..loginFailure = ProfileFailure.credentials;
    final controller = MembersController(api);
    addTearDown(controller.dispose);
    final store = MemoryLoginStore();
    await showAccount(tester, controller, store);
    await submit(tester, remember: true);
    expect(controller.authenticated, isFalse);
    expect(store.value, isNull);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('loginPassword')))
          .controller!
          .text,
      isEmpty,
    );
  });

  testWidgets(
    'Credential storage failure is visible without losing the successful session',
    (tester) async {
      final controller = MembersController(FixtureProfiles());
      addTearDown(controller.dispose);
      await showAccount(tester, controller, FailingLoginStore());
      await submit(tester, remember: true);
      expect(controller.authenticated, isTrue);
      expect(find.textContaining('gespeicherten Zugangsdaten'), findsOneWidget);
    },
  );

  testWidgets(
    'English checkbox remains usable on a narrow screen with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = MembersController(FixtureProfiles());
      addTearDown(controller.dispose);
      await showAccount(tester, controller, MemoryLoginStore(), language: 'en');
      expect(find.text('Save sign-in details'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('rememberLogin')));
      await tester.tap(find.byKey(const ValueKey('rememberLogin')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('rememberLogin')),
            )
            .value,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
