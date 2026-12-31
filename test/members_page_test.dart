import 'package:bni_app/privacy/privacy_service.dart';
import 'package:bni_app/main.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/nearby_fixtures.dart';
import 'support/map_fixtures.dart';
import 'support/members_fixtures.dart';

class SessionAwareProfiles extends FixtureProfiles {
  ProfileFailure? sessionFailure;
  int sessionChecks = 0;
  @override
  Future<AppBaseSession> currentSession(String token) async {
    sessionChecks++;
    if (sessionFailure case final failure?) throw ProfileException(failure);
    return super.currentSession(token);
  }
}

Future<void> openAccount(
  WidgetTester tester,
  FixtureProfiles api, {
  String language = 'de',
}) async {
  await tester.pumpWidget(
    BniApp(
      initialLocale: Locale(language),
      profileApi: api,
      privacyService: MemoryPrivacyService(),
      memberStore: MemoryMemberStore(),
      loginStore: MemoryLoginStore(),
      nearbyApi: FixtureNearbyApi(),
      locationService: FixtureLocation(),
      mapTileProvider: FixtureTiles(),
      chapterSource: FixtureChapters(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('accountMenu')));
  await tester.pumpAndSettle();
}

Future<void> signIn(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('loginIdentifier')),
    'testkonto',
  );
  await tester.enterText(
    find.byKey(const ValueKey('loginPassword')),
    'testpasswort',
  );
  await tester.ensureVisible(find.byKey(const ValueKey('privacyAccept')));
  if (tester
          .widget<CheckboxListTile>(find.byKey(const ValueKey('privacyAccept')))
          .value !=
      true) {
    await tester.tap(find.byKey(const ValueKey('privacyAccept')));
  }
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('login')));
  await tester.tap(find.byKey(const ValueKey('login')));
  await tester.pumpAndSettle();
  if (find.byKey(const ValueKey('openMyChapter')).evaluate().isNotEmpty) {
    await tester.ensureVisible(find.byKey(const ValueKey('openMyChapter')));
    await tester.tap(find.byKey(const ValueKey('openMyChapter')));
    await tester.pumpAndSettle();
  }
}

Future<void> signOut(WidgetTester tester) async {
  for (
    var attempt = 0;
    attempt < 4 && find.byKey(const ValueKey('accountMenu')).evaluate().isEmpty;
    attempt++
  ) {
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const ValueKey('accountMenu')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('logout')));
  await tester.tap(find.byKey(const ValueKey('logout')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Account owns login; chapter is only visible after login', (
    tester,
  ) async {
    final api = FixtureProfiles();
    await tester.pumpWidget(
      BniApp(
        initialLocale: const Locale('de'),
        profileApi: api,
        privacyService: MemoryPrivacyService(),
        memberStore: MemoryMemberStore(),
        loginStore: MemoryLoginStore(),
        nearbyApi: FixtureNearbyApi(),
        locationService: FixtureLocation(),
        mapTileProvider: FixtureTiles(),
        chapterSource: FixtureChapters(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mein Konto'), findsOneWidget);
    expect(find.byKey(const ValueKey('membersMenu')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('accountMenu')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('loginIdentifier')),
      'testkonto',
    );
    await tester.enterText(
      find.byKey(const ValueKey('loginPassword')),
      'testpasswort',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('privacyAccept')));
    if (tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('privacyAccept')),
            )
            .value !=
        true) {
      await tester.tap(find.byKey(const ValueKey('privacyAccept')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('login')));
    await tester.tap(find.byKey(const ValueKey('login')));
    await tester.pumpAndSettle();
    expect(find.text('Mein Konto'), findsOneWidget);
    expect(find.text('Testkonto'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.byType(SliverGrid), findsNothing);
    expect(api.reads, 1); // The own portrait uses the existing chapter cache.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final account = find.byKey(const ValueKey('accountMenu'));
    final chapter = find.byKey(const ValueKey('membersMenu'));
    final settings = find.byKey(const ValueKey('adminMenu'));
    expect(
      tester.getTopLeft(account).dx,
      lessThan(tester.getTopLeft(chapter).dx),
    );
    expect(
      tester.getTopLeft(chapter).dx,
      lessThan(tester.getTopLeft(settings).dx),
    );
    final beforeChapter = api.reads;
    await tester.tap(chapter);
    await tester.pumpAndSettle();
    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(
      api.reads,
      beforeChapter,
    ); // Fresh own roster is reused for one hour.
    await signOut(tester);
    expect(find.byType(TextFormField), findsNWidgets(2));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mein Konto'), findsOneWidget);
    expect(find.byKey(const ValueKey('membersMenu')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'My chapter uses member cards with names, specialty and profile details',
    (tester) async {
      final api = FixtureProfiles();
      await openAccount(tester, api);
      expect(find.text('Mein Konto'), findsOneWidget);
      await signIn(tester);
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(
        find.byKey(const ValueKey('member-synthetic-kim')),
        findsOneWidget,
      );
      expect(find.text('Gewerk nicht hinterlegt'), findsNothing);
      expect(find.text('Gestaltung'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('member-synthetic-alex')),
      );
      await tester.tap(find.byKey(const ValueKey('member-synthetic-alex')));
      await tester.pumpAndSettle();
      expect(find.text('Profil'), findsOneWidget);
      expect(find.text('Gewerk'), findsOneWidget);
      expect(find.text('Beratung & Gestaltung'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Login, search, details and logout work without removed source-age text',
    (tester) async {
      final api = FixtureProfiles();
      await openAccount(tester, api);
      expect(find.text('Mit AppBase anmelden'), findsOneWidget);
      expect(api.reads, 0);
      await signIn(tester);
      expect(api.identifier, 'testkonto');
      expect(find.text('Kim Muster'), findsOneWidget);
      expect(
        find.textContaining('Der Datenbestand ist veraltet.'),
        findsNothing,
      );
      await tester.enterText(
        find.byKey(const ValueKey('memberSearch')),
        'gestaltung',
      );
      await tester.pumpAndSettle();
      expect(find.text('Kim Muster'), findsNothing);
      await tester.tap(find.text('Alex Beispiel'));
      await tester.pumpAndSettle();
      expect(find.text('Beratung & Gestaltung'), findsOneWidget);
      expect(find.text('+49 000 000000'), findsOneWidget);
      await signOut(tester);
      expect(api.logouts, 1);
      expect(find.text('Mit AppBase anmelden'), findsOneWidget);
      expect(find.text('Alex Beispiel'), findsNothing);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Missing backend and denied profiles show explicit errors', (
    tester,
  ) async {
    final api = FixtureProfiles()..readFailure = ProfileFailure.unavailable;
    await openAccount(tester, api);
    await signIn(tester);
    expect(find.textContaining('noch nicht eingerichtet'), findsOneWidget);
    expect(find.byKey(const ValueKey('memberSearch')), findsNothing);
    api.readFailure = ProfileFailure.forbidden;
    await tester.tap(find.byKey(const ValueKey('refreshMembers')));
    await tester.pumpAndSettle();
    expect(find.textContaining('keine Lesefreigabe'), findsOneWidget);
    expect(find.text('Kim Muster'), findsNothing);
  });

  testWidgets(
    'Invalid login clears the password; expired session returns to login',
    (tester) async {
      final api = FixtureProfiles()..loginFailure = ProfileFailure.credentials;
      await openAccount(tester, api);
      await signIn(tester);
      expect(
        find.text('Benutzerkennung oder Passwort ist falsch.'),
        findsOneWidget,
      );
      final field = tester.widget<TextFormField>(
        find.byKey(const ValueKey('loginPassword')),
      );
      expect(field.controller!.text, isEmpty);
      api.loginFailure = null;
      await signIn(tester);
      api.readFailure = ProfileFailure.expired;
      await tester.tap(find.byKey(const ValueKey('refreshMembers')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Deine Sitzung ist abgelaufen.'),
        findsOneWidget,
      );
      expect(find.text('Kim Muster'), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Mein Konto'));
      await tester.pumpAndSettle();
      expect(find.text('Mein Konto'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
    },
  );

  testWidgets('English UI and small display support large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = FixtureProfiles();
    await openAccount(tester, api, language: 'en');
    expect(find.text('Sign in with AppBase'), findsOneWidget);
    await signIn(tester);
    expect(find.text('My chapter'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final tile = find.byKey(const ValueKey('member-synthetic-alex'));
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // A tall accessible card can exceed the viewport; scroll its name into view.
    for (
      var attempt = 0;
      attempt < 10 &&
          tester.getBottomRight(find.text('Alex Beispiel')).dy > 460;
      attempt++
    ) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Alex Beispiel'));
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Home keeps session while navigating, a new app instance does not',
    (tester) async {
      final api = FixtureProfiles();
      await openAccount(tester, api);
      await signIn(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('membersMenu')));
      await tester.pumpAndSettle();
      expect(find.text('Kim Muster'), findsOneWidget);
      expect(api.logins, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await openAccount(tester, api);
      expect(find.text('Mit AppBase anmelden'), findsOneWidget);
      expect(find.text('Kim Muster'), findsNothing);
    },
  );

  testWidgets(
    'Reopening reuses a fresh roster; explicit reload detects revoked chapter access',
    (tester) async {
      final api = FixtureProfiles();
      await openAccount(tester, api);
      await signIn(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final previousReads = api.reads;
      api.readFailure = ProfileFailure.forbidden;
      await tester.tap(find.byKey(const ValueKey('membersMenu')));
      await tester.pumpAndSettle();
      expect(api.reads, previousReads);
      expect(find.text('Kim Muster'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('refreshMembers')));
      await tester.pumpAndSettle();
      expect(api.reads, previousReads + 1);
      expect(find.text('Kim Muster'), findsNothing);
      expect(find.textContaining('keine Lesefreigabe'), findsOneWidget);
    },
  );

  testWidgets('Resuming from background revalidates the personal session', (
    tester,
  ) async {
    final api = SessionAwareProfiles();
    await openAccount(tester, api);
    await signIn(tester);
    api.sessionFailure = ProfileFailure.expired;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('Kim Muster'), findsNothing);
    expect(
      find.textContaining('Deine Sitzung ist abgelaufen.'),
      findsOneWidget,
    );
  });
}
