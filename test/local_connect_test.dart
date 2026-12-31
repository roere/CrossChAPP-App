import 'package:bni_app/privacy/privacy_service.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/local_connect/local_bluetooth.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/local_connect/local_connect_page.dart';
import 'package:bni_app/local_connect/self_profile.dart';
import 'package:bni_app/members/account_page.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/network/personal_json.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

const synthetic = LocalCard(
  name: 'Synthetic Person',
  chapter: 'Synthetic Chapter',
  company: 'Synthetic Company',
  phone: '+49 000 000',
  email: 'synthetic@example.org',
  website: 'https://example.org/',
);
Map<String, dynamic> selfReply() => {
  'ok': true,
  'schema_version': 1,
  'generated_at': '2026-12-14T21:00:00.000000Z',
  'account_id': '1001',
  'chapter': {'id': '12345', 'name': synthetic.chapter},
  'profile': {
    'id': 'synthetic-profile',
    'full_name': synthetic.name,
    'company': synthetic.company,
    'phone': synthetic.phone,
    'email': synthetic.email,
    'website_url': synthetic.website,
  },
};

class FixtureSelf implements SelfProfileApi {
  Completer<SelfProfile>? pending;
  ProfileFailure? failure;
  @override
  Future<SelfProfile> read(AppBaseSession session) async {
    if (failure != null) throw ProfileException(failure!);
    return pending == null
        ? SelfProfile(session.accountId, 'synthetic-profile', synthetic)
        : pending!.future;
  }
}

class FixtureBluetooth implements LocalBluetoothService {
  final stream = StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  int starts = 0, stops = 0, approvals = 0;
  LocalCard? sent;
  @override
  Stream<Map<Object?, Object?>> get events => stream.stream;
  @override
  Future<String> status() async => 'ready';
  @override
  Future<void> start(LocalCard card) async {
    starts++;
    sent = card;
    emit('searching', true);
  }

  @override
  Future<void> connect(String id) async {
    emit('approval', true);
  }

  @override
  Future<void> approve() async {
    approvals++;
    emit('waiting', true);
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> settings() async {}
  void emit(String value, bool active) =>
      stream.add({'type': 'state', 'state': value, 'active': active});
}

void main() {
  test(
    'Contact selection sends no deselected fields, tokens, profile IDs or GPS',
    () {
      final wire = synthetic
          .select(company: false, phone: false, email: false, website: false)
          .encode();
      final card = LocalCard.decode(utf8.encode(wire));
      expect(card.name, synthetic.name);
      expect(card.chapter, synthetic.chapter);
      expect(card.company, isNull);
      expect(card.email, isNull);
      expect(card.phone, isNull);
      expect(card.website, isNull);
      expect(wire, isNot(contains('account_id')));
      expect(wire, isNot(contains('latitude')));
      expect(wire, isNot(contains(testSessionToken)));
    },
  );
  test('Peer cards reject duplicate keys, overflow, unknown fields and unsafe links', () {
    final original = synthetic.encode();
    for (final source in [
      original.replaceFirst(
        '"schema_version":1',
        '"schema_version":1,"schema_version":1',
      ),
      original.replaceFirst(
        '"name":"Synthetic Person"',
        '"name":"${'x' * 513}"',
      ),
      original.replaceFirst(
        '"schema_version":1',
        '"schema_version":1,"latitude":1',
      ),
      original.replaceFirst('https://example.org/', 'https://127.0.0.1/'),
      original.replaceFirst(
        'https://example.org/',
        'https://example.org/?token=secret',
      ),
      ' ' * 4097,
    ]) {
      expect(
        () => LocalCard.decode(utf8.encode(source)),
        throwsFormatException,
      );
    }
  });
  test('Own profile request uses only the signed-in session and binds returned account', () async {
    final requests = <http.Request>[];
    final api = AppBaseSelfProfile(
      wire: PersonalJson(
        clientFactory: () => MockClient((r) async {
          requests.add(r);
          return http.Response(
            jsonEncode(selfReply()),
            200,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'private, no-store',
            },
          );
        }),
      ),
    );
    final profile = await api.read(
      const AppBaseSession(
        testSessionToken,
        'Ignored display name',
        accountId: '1001',
      ),
    );
    expect(profile.card.name, synthetic.name);
    expect(requests.single.url.path, AppBaseSelfProfile.path);
    expect(requests.single.url.query, isEmpty);
    expect(requests.single.body, isEmpty);
    expect(
      requests.single.headers['Authorization'],
      'Bearer $testSessionToken',
    );
  });
  test(
    'A different account or extra private profile fields fail closed',
    () async {
      for (final mode in ['other', 'extra', 'missing']) {
        final reply = selfReply();
        if (mode == 'other') reply['account_id'] = '1002';
        if (mode == 'extra') {
          (reply['profile'] as Map)['password'] = 'never-transfer';
        }
        if (mode == 'missing') (reply['profile'] as Map).remove('id');
        final api = AppBaseSelfProfile(
          wire: PersonalJson(
            clientFactory: () => MockClient(
              (_) async => http.Response(
                jsonEncode(reply),
                200,
                headers: {
                  'content-type': 'application/json',
                  'cache-control': 'private, no-store',
                },
              ),
            ),
          ),
        );
        await expectLater(
          api.read(
            const AppBaseSession(testSessionToken, '', accountId: '1001'),
          ),
          throwsA(isA<ProfileException>()),
        );
      }
    },
  );
  test('Loading a real bound projection never starts the radio; background never restarts it', () async {
    final account = MembersController(FixtureProfiles());
    await account.login('synthetic', 'unused', loadMembers: false);
    final radio = FixtureBluetooth();
    final c = LocalConnectController(radio, FixtureSelf(), account);
    await c.loadProfile();
    expect(radio.starts, 0);
    await c.start();
    expect(radio.starts, 1);
    expect(radio.sent!.phone, isNull);
    c.background();
    await Future<void>.delayed(Duration.zero);
    expect(c.active, isFalse);
    expect(radio.stops, greaterThan(0));
    expect(radio.starts, 1);
    await account.logout();
    expect(c.profile, isNull);
    c.dispose();
    account.dispose();
    await radio.stream.close();
  });
  test('Late profile response after logout cannot revive the own card or start Bluetooth', () async {
    final account = MembersController(FixtureProfiles());
    await account.login('synthetic', 'unused', loadMembers: false);
    final profiles = FixtureSelf()..pending = Completer<SelfProfile>();
    final radio = FixtureBluetooth();
    final c = LocalConnectController(radio, profiles, account);
    final pending = c.loadProfile();
    await account.logout();
    profiles.pending!.complete(
      const SelfProfile('1001', 'synthetic', synthetic),
    );
    await pending;
    expect(c.profile, isNull);
    await c.start();
    expect(radio.starts, 0);
    c.dispose();
    account.dispose();
    await radio.stream.close();
  });
  testWidgets(
    'Signed-in entry has only Start; discovery and bilateral approval open after tapping it',
    (tester) async {
      final account = MembersController(FixtureProfiles());
      await account.login('synthetic', 'unused', loadMembers: false);
      await account.rememberSelfProfile(
        account.session!,
        const SelfProfile('1001', 'synthetic-profile', synthetic),
        account.selfProfileRevision,
      );
      final radio = FixtureBluetooth();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: LocalConnectPage(
            members: account,
            onLogin: () {},
            bluetooth: radio,
            profiles: FixtureSelf(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(synthetic.name), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        tester.widgetList<Text>(find.byType(Text)).map((w) => w.data),
        unorderedEquals(['Vor Ort verbinden', 'Bluetooth-Suche starten']),
      );
      expect(find.byKey(const ValueKey('localLogin')), findsNothing);
      expect(find.text('Eigenes Profil laden'), findsNothing);
      expect(radio.starts, 0);
      await tester.ensureVisible(find.byKey(const ValueKey('localStart')));
      await tester.tap(find.byKey(const ValueKey('localStart')));
      await tester.pumpAndSettle();
      expect(find.text('Bluetooth-Suche'), findsOneWidget);
      expect(radio.sent!.phone, isNull);
      expect(radio.sent!.email, isNull);
      expect(radio.approvals, 0);
      radio.emit('approval', true);
      await tester.pumpAndSettle();
      expect(find.text(synthetic.name), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('localApprove')));
      await tester.tap(find.byKey(const ValueKey('localApprove')));
      await tester.pumpAndSettle();
      expect(radio.approvals, 1);
      radio.stream.add({
        'type': 'card',
        'card': Uint8List.fromList(utf8.encode(synthetic.encode())),
      });
      radio.emit('complete', false);
      await tester.pumpAndSettle();
      expect(find.text('Empfangene Kontaktdaten'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(radio.stops, greaterThan(0));
      account.dispose();
      await radio.stream.close();
    },
  );
  testWidgets(
    'Anonymous English screen offers login instead of Bluetooth, including large text',
    (tester) async {
      final account = MembersController(FixtureProfiles());
      final radio = FixtureBluetooth();
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: LocalConnectPage(
            members: account,
            onLogin: () {},
            bluetooth: radio,
            profiles: FixtureSelf(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        tester.widgetList<Text>(find.byType(Text)).map((w) => w.data),
        unorderedEquals(['Connect in person', 'Sign in']),
      );
      expect(find.byKey(const ValueKey('localStart')), findsNothing);
      expect(find.text('Load my profile'), findsNothing);
      expect(radio.starts, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      account.dispose();
      await radio.stream.close();
    },
  );
  testWidgets(
    'Login opens the account form; returning loads the own card without starting Bluetooth',
    (tester) async {
      final account = MembersController(FixtureProfiles());
      final radio = FixtureBluetooth();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) => LocalConnectPage(
              members: account,
              bluetooth: radio,
              profiles: FixtureSelf(),
              onLogin: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AccountPage(
                    controller: account,
                    loginStore: MemoryLoginStore(),
                    privacyService: MemoryPrivacyService(),
                    onOpenChapter: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('localStart')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('localLogin')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('loginIdentifier')),
        'synthetic',
      );
      await tester.enterText(
        find.byKey(const ValueKey('loginPassword')),
        'unused',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('privacyAccept')));
      await tester.tap(find.byKey(const ValueKey('privacyAccept')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('login')));
      await tester.tap(find.byKey(const ValueKey('login')));
      await tester.pumpAndSettle();
      expect(account.authenticated, isTrue);
      Navigator.of(tester.element(find.byType(AccountPage))).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('localLogin')), findsNothing);
      expect(find.text(synthetic.name), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.byKey(const ValueKey('localStart')), findsOneWidget);
      expect(radio.starts, 0);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      await radio.stream.close();
    },
  );
  testWidgets(
    'Back during profile loading restores the one-button entry and cancels the pending radio start',
    (tester) async {
      final account = MembersController(FixtureProfiles());
      await account.login('synthetic', 'unused', loadMembers: false);
      final radio = FixtureBluetooth();
      final profiles = FixtureSelf()..pending = Completer<SelfProfile>();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: LocalConnectPage(
            members: account,
            onLogin: () {},
            bluetooth: radio,
            profiles: profiles,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('localStart')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      Navigator.of(tester.element(find.text('Bluetooth-Suche'))).pop();
      profiles.pending!.complete(
        const SelfProfile('1001', 'synthetic-profile', synthetic),
      );
      await tester.pumpAndSettle();
      expect(radio.starts, 0);
      expect(
        tester.widgetList<Text>(find.byType(Text)).map((w) => w.data),
        unorderedEquals(['Vor Ort verbinden', 'Bluetooth-Suche starten']),
      );
      expect(find.byType(FilledButton), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      await radio.stream.close();
    },
  );
  testWidgets(
    'Bluetooth action retries a failed own-profile load and only then starts discovery',
    (tester) async {
      final account = MembersController(FixtureProfiles());
      await account.login('synthetic', 'unused', loadMembers: false);
      final radio = FixtureBluetooth();
      final profiles = FixtureSelf()..failure = ProfileFailure.unavailable;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: LocalConnectPage(
            members: account,
            onLogin: () {},
            bluetooth: radio,
            profiles: profiles,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('localLogin')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('localStart')));
      await tester.tap(find.byKey(const ValueKey('localStart')));
      await tester.pumpAndSettle();
      expect(radio.starts, 0);
      expect(find.byKey(const ValueKey('localProfileError')), findsOneWidget);
      profiles.failure = null;
      await tester.tap(find.byKey(const ValueKey('localStart')));
      await tester.pumpAndSettle();
      expect(radio.starts, 1);
      expect(radio.sent!.name, synthetic.name);
      expect(radio.sent!.phone, isNull);
      expect(find.byKey(const ValueKey('localProfileError')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      await radio.stream.close();
    },
  );
}
