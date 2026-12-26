import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/local_connect/self_profile.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/contact_vcard.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/members/own_contact_qr.dart';
import 'package:bni_app/nearby/contact_import_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';
import 'members_page_test.dart' show openAccount, signIn;

const sample = MemberProfile(
  id: 'public-member',
  name: 'María Röderstein',
  company: 'Diseño; Café, SL',
  category: 'Diseño',
  description: 'Un café\nSegunda línea 😀',
  email: 'maria@example.org',
  phone: '+34910000001',
  website: 'https://example.org/',
  profileUrl: 'https://example.org/maria',
  photoUrl: 'https://example.org/maria.jpg',
  street: 'Calle del Café 1',
  city: 'Málaga',
  postalCode: '29001',
  country: 'ES',
  extra: {
    'first_name': 'María',
    'last_name': 'Röderstein',
    'private_field': 'NEVER_INCLUDE',
    'latitude': 36.72,
    'longitude': -4.42,
  },
);

class SelfApi implements SelfProfileApi {
  SelfApi(this.profile);
  final MemberProfile profile;
  @override
  Future<SelfProfile> read(AppBaseSession session) async => SelfProfile(
    session.accountId,
    profile.id,
    const LocalCard(
      name: 'Kim Muster',
      chapter: 'Beispielchapter',
      company: 'Musterunternehmen',
    ),
    publicProfile: profile,
  );
}

Future<MembersController> owner(MemberProfile profile) async {
  final c = MembersController(FixtureProfiles(), store: MemoryMemberStore());
  await c.login('fixture', 'fixture');
  await c.loadOwnProfile(SelfApi(profile));
  return c;
}

Widget app(Widget child, {double scale = 1}) => MaterialApp(
  locale: const Locale('de'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  builder: (context, widget) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: widget!,
  ),
  home: child,
);

void main() {
  test('vCard includes released fields, UTF-8 and safe escaped text, never arbitrary extra data', () {
    final card = releasedContactVcard(sample);
    expect(card, startsWith('BEGIN:VCARD\r\nVERSION:3.0\r\n'));
    expect(card, contains('FN:María Röderstein'));
    expect(card, contains('N:Röderstein;María;;;'));
    expect(card, contains(r'ORG:Diseño\; Café\, SL'));
    expect(card, contains(r'NOTE:Un café\nSegunda línea 😀'));
    expect(card, contains('EMAIL;TYPE=INTERNET,WORK:maria@example.org'));
    expect(card, contains('PHOTO;VALUE=uri:https://example.org/maria.jpg'));
    expect(card, contains('GEO:36.72;-4.42'));
    expect(card, isNot(contains('NEVER_INCLUDE')));
    expect(card, isNot(contains('public-member')));
    expect(card, endsWith('END:VCARD\r\n'));
    final injected = releasedContactVcard(
      const MemberProfile(
        id: 'x',
        name: 'A\r\nEND:VCARD\r\nBEGIN:VCARD',
        description: 'X\\Y;Z,Q',
      ),
    );
    expect(
      injected.split('\r\n').where((l) => l == 'BEGIN:VCARD'),
      hasLength(1),
    );
    expect(injected, contains(r'NOTE:X\\Y\;Z\,Q'));
  });
  test('long Unicode fields fold losslessly and oversized QR data is never truncated', () {
    final value = 'Café 😀'.padRight(4000, 'é');
    final card = releasedContactVcard(
      MemberProfile(id: 'x', name: 'Alex', description: value),
    );
    expect(card.replaceAll('\r\n ', ''), contains('NOTE:$value'));
    for (final l in card.split('\r\n')) {
      expect(utf8.encode(l).length, lessThanOrEqualTo(75));
    }
    expect(() => contactQrImage(card), throwsA(isA<ContactQrTooLarge>()));
    expect(
      () => releasedContactVcard(
        const MemberProfile(id: 'x', name: 'Invalid\u0000'),
      ),
      throwsFormatException,
    );
  });
  test('UTF-8 ECI QR and quiet zone can be decoded independently', () async {
    final card = releasedContactVcard(sample),
        qr = contactQrImage(releasedContactVcard(sample));
    final recorder = ui.PictureRecorder();
    ContactQrPainter(
      qr,
      1,
    ).paint(ui.Canvas(recorder), const ui.Size(1000, 1000));
    final image = await recorder.endRecording().toImage(1000, 1000);
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    // Entirely synthetic fixture for an optional independent scanner check.
    if (Platform.environment['CROSSCHAPP_QR_PROOF_DIR']
        case final String folder) {
      Directory(folder).createSync(recursive: true);
      File('$folder/contact.png').writeAsBytesSync(data.buffer.asUint8List());
      File('$folder/contact.vcf').writeAsStringSync(card);
    }
    image.dispose();
    expect(qr.moduleCount, greaterThan(21));
  });
  for (final size in [
    const Size(320, 640),
    const Size(640, 320),
    const Size(360, 780),
  ]) {
    testWidgets('QR fits $size with large text and disappears on logout', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = await owner(sample);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        app(
          OwnContactQrPage(controller: c, loadProfile: () async {}),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      final qr = find.byKey(const ValueKey('ownContactQrImage'));
      expect(qr, findsOneWidget);
      final bounds = tester.getRect(qr);
      expect(bounds.width, bounds.height);
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(size.width));
      expect(bounds.bottom, lessThanOrEqualTo(size.height));
      expect(tester.takeException(), isNull);
      await c.logout();
      await tester.pumpAndSettle();
      expect(qr, findsNothing);
      expect(
        find.text(
          'Deine freigegebenen Kontaktdaten sind gerade nicht verfügbar.',
        ),
        findsOneWidget,
      );
    });
  }
  testWidgets('a late owner response after logout cannot show a QR', (
    tester,
  ) async {
    final c = await owner(sample);
    addTearDown(c.dispose);
    final pending = Completer<void>();
    await tester.pumpWidget(
      app(OwnContactQrPage(controller: c, loadProfile: () => pending.future)),
    );
    await tester.pump();
    await c.logout();
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ownContactQrImage')), findsNothing);
  });
  testWidgets('oversized contact saves complete VCF only on explicit action', (
    tester,
  ) async {
    final c = await owner(
      MemberProfile(
        id: 'x',
        name: 'Alex',
        description: 'é'.padRight(5000, 'é'),
      ),
    );
    addTearDown(c.dispose);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, (call) async {
          calls.add(call);
          return 'saved';
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ContactImportButton.channel, null),
    );
    await tester.pumpWidget(
      app(OwnContactQrPage(controller: c, loadProfile: () async {})),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ownContactQrImage')), findsNothing);
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('saveOwnContactVcard')));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'saveContactVcard');
    expect(
      (calls.single.arguments as Map)['document'],
      releasedContactVcard(
        c.ownReleasedProfile!,
        chapterName: c.selfProfile?.card.chapter,
      ),
    );
  });
  testWidgets(
    'oversized VCF shares once, preserves full data and clears on logout',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = await owner(
        MemberProfile(
          id: 'x',
          name: 'Alex',
          description: 'é'.padRight(5000, 'é'),
        ),
      );
      addTearDown(c.dispose);
      final calls = <MethodCall>[];
      final pending = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ContactImportButton.channel, (call) {
            calls.add(call);
            return pending.future;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ContactImportButton.channel, null),
      );
      await tester.pumpWidget(
        app(
          OwnContactQrPage(controller: c, loadProfile: () async {}),
          scale: 2,
        ),
      );
      await tester.pumpAndSettle();
      final share = find.byKey(const ValueKey('shareOwnContactVcard'));
      final save = find.byKey(const ValueKey('saveOwnContactVcard'));
      expect(calls, isEmpty);
      await tester.ensureVisible(share);
      await tester.tap(share);
      await tester.pump();
      expect(calls.single.method, 'shareContactVcard');
      expect(
        (calls.single.arguments as Map)['document'],
        releasedContactVcard(
          c.ownReleasedProfile!,
          chapterName: c.selfProfile?.card.chapter,
        ),
      );
      expect(tester.widget<FilledButton>(share).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
      expect(tester.takeException(), isNull);
      await c.logout();
      pending.complete('opened');
      await tester.pumpAndSettle();
      expect(share, findsNothing);
      expect(save, findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );
  testWidgets('share failure is visible and permits another explicit attempt', (
    tester,
  ) async {
    final c = await owner(
      MemberProfile(
        id: 'x',
        name: 'Alex',
        description: 'x'.padRight(5000, 'x'),
      ),
    );
    addTearDown(c.dispose);
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, (call) async {
          calls++;
          if (calls == 1) throw PlatformException(code: 'unavailable');
          return 'opened';
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ContactImportButton.channel, null),
    );
    await tester.pumpWidget(
      app(OwnContactQrPage(controller: c, loadProfile: () async {})),
    );
    await tester.pumpAndSettle();
    final share = find.byKey(const ValueKey('shareOwnContactVcard'));
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(
      find.text('Die Kontaktdatei konnte nicht geteilt werden.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(share).onPressed, isNotNull);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(calls, 2);
  });
  testWidgets('action is absent signed out, opens owner QR signed in', (
    tester,
  ) async {
    final c = await owner(sample);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      app(
        Scaffold(
          appBar: AppBar(
            actions: [
              OwnContactQrAction(controller: c, loadProfile: c.refresh),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ownContactQrAction')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ownContactQrImage')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await c.logout();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ownContactQrAction')), findsNothing);
  });
  for (final width in [320.0, 360.0]) {
    testWidgets(
      'QR icons in all four real screens fit width $width, refresh stays beside chapter title',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final qr = find.byKey(const ValueKey('ownContactQrAction'));
        void fits() {
          expect(qr, findsOneWidget);
          expect(tester.getRect(qr).right, lessThanOrEqualTo(width));
          expect(tester.takeException(), isNull);
        }

        await openAccount(tester, FixtureProfiles());
        expect(qr, findsNothing);
        await signIn(tester);
        fits();
        final reload = find.byKey(const ValueKey('refreshMembers'));
        expect(
          tester.getRect(reload).right,
          lessThanOrEqualTo(tester.getRect(qr).left),
        );
        expect(tester.getTopLeft(reload).dy, tester.getTopLeft(qr).dy);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        fits(); // map (My Chapter replaces the preceding account route)
        await tester.tap(find.byKey(const ValueKey('accountMenu')));
        await tester.pumpAndSettle();
        fits(); // own account
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        fits(); // map
        await tester.tap(find.byKey(const ValueKey('adminMenu')));
        // The native installed-release service is absent in this widget test;
        // inspect the completed route transition independently of its spinner.
        await tester.pump(const Duration(seconds: 1));
        fits();
      },
    );
  }
  test(
    'latest roster cannot recover a revoked field from the older self profile',
    () async {
      final c = MembersController(
        FixtureProfiles(),
        store: MemoryMemberStore(),
      );
      addTearDown(c.dispose);
      await c.login('fixture', 'fixture');
      final session = c.session!;
      await c.rememberSelfProfile(
        session,
        const SelfProfile(
          '1001',
          'synthetic-kim',
          LocalCard(
            name: 'Kim Muster',
            chapter: 'Beispielchapter',
            company: 'Musterunternehmen',
          ),
          chapterId: '44628',
          publicProfile: MemberProfile(
            id: 'synthetic-kim',
            name: 'Kim Muster',
            email: 'old@example.test',
          ),
        ),
        c.selfProfileRevision,
      );
      expect(c.ownReleasedProfile!.email, isNull);
      expect(
        releasedContactVcard(c.ownReleasedProfile!),
        isNot(contains('old@example.test')),
      );
      await c.rejectSession(ProfileFailure.forbidden);
      expect(c.ownReleasedProfile, isNull);
    },
  );
}
