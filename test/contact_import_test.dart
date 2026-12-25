import 'dart:async';
import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/member_photo.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/nearby/contact_import_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final photo = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class Photos extends ProfilePhotoLoader {
  int requests = 0;
  Completer<Uint8List?>? pending;
  @override
  Future<Uint8List?> load(String url) async {
    requests++;
    return pending?.future;
  }
}

void main() {
  late List<MethodCall> calls;
  late Future<bool?> Function() respond;
  setUp(() {
    calls = [];
    respond = () async => true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, (call) async {
          calls.add(call);
          return respond();
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, null),
  );
  Future<void> show(
    WidgetTester tester,
    MemberProfile member, {
    bool Function()? allowed,
    Photos? photos,
    String locale = 'de',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ContactImportButton(
            member: member,
            isAllowed: allowed ?? () => true,
            photoLoader: photos,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const button = ValueKey('importNearbyContact');
  testWidgets(
    'Export is explicit, released fields only; received photo wins over URL',
    (tester) async {
      final loader = Photos();
      await show(
        tester,
        MemberProfile(
          id: 'private-member-id',
          name: 'René Muster',
          company: 'Firma',
          phone: '+49 123',
          email: 'muster@example.org',
          website: 'https://example.org',
          profileUrl: 'https://example.org/profile',
          photoUrl: 'https://example.org/photo.jpg',
          photoBytes: photo,
          street: 'Musterweg 1',
          postalCode: '12345',
          city: 'Musterstadt',
          country: 'DE',
          category: 'Beratung',
          description: 'Veröffentlichter Text',
          extra: const {'latitude': 50.0, 'longitude': 7.0},
        ),
        photos: loader,
      );
      expect(calls, isEmpty);
      expect(loader.requests, 0);
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byTooltip('In Adressbuch übernehmen'), findsOneWidget);
      expect(find.text('In Adressbuch übernehmen'), findsNothing);
      await tester.tap(find.byKey(button));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect(calls.single.method, 'insert');
      final data = calls.single.arguments as Map;
      expect(data['name'], 'René Muster');
      expect(data['email'], 'muster@example.org');
      expect(data['phone'], '+49 123');
      expect(data['company'], 'Firma');
      expect(data['street'], 'Musterweg 1');
      expect(data['photo'], photo);
      expect(data['notes'], contains('Veröffentlichter Text'));
      expect(data.keys.toSet(), {
        'name',
        'company',
        'phone',
        'email',
        'website',
        'profileUrl',
        'street',
        'postalCode',
        'city',
        'country',
        'notes',
        'photo',
      });
      expect(loader.requests, 0);
      expect(find.byType(SnackBar), findsNothing);
    },
  );
  testWidgets('Revoked profile cannot be exported', (tester) async {
    await show(
      tester,
      const MemberProfile(id: 'x', name: 'Name'),
      allowed: () => false,
    );
    await tester.tap(find.byKey(button));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });
  testWidgets('Revocation while fetching the photo prevents handoff', (
    tester,
  ) async {
    var allowed = true;
    final loader = Photos()..pending = Completer<Uint8List?>();
    await show(
      tester,
      const MemberProfile(
        id: 'x',
        name: 'Name',
        photoUrl: 'https://example.org/photo.jpg',
      ),
      allowed: () => allowed,
      photos: loader,
    );
    await tester.tap(find.byKey(button));
    await tester.pump();
    expect(loader.requests, 1);
    allowed = false;
    loader.pending!.complete(photo);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });
  testWidgets('Missing photo still allows the contact fields', (tester) async {
    final loader = Photos();
    await show(
      tester,
      const MemberProfile(
        id: 'x',
        name: 'Name',
        photoUrl: 'https://example.org/photo.jpg',
      ),
      photos: loader,
    );
    await tester.tap(find.byKey(button));
    await tester.pumpAndSettle();
    expect(loader.requests, 1);
    expect(calls, hasLength(1));
    expect((calls.single.arguments as Map)['photo'], isNull);
  });
  testWidgets('No duplicate handoff from repeated taps while opening', (
    tester,
  ) async {
    final pending = Completer<bool?>();
    respond = () => pending.future;
    await show(tester, const MemberProfile(id: 'x', name: 'Name'));
    await tester.tap(find.byKey(button));
    await tester.pump();
    await tester.tap(find.byKey(button));
    await tester.pump();
    expect(calls, hasLength(1));
    pending.complete(true);
    await tester.pumpAndSettle();
  });
  testWidgets('Missing contacts app reports failure without claiming a save', (
    tester,
  ) async {
    respond = () async => false;
    await show(tester, const MemberProfile(id: 'x', name: 'Name'));
    await tester.tap(find.byKey(button));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Die Kontakte-App konnte nicht geöffnet werden. Bitte versuche es erneut.',
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
  });
  testWidgets('Unavailable native bridge has a localized English error', (
    tester,
  ) async {
    respond = () async => throw MissingPluginException();
    await show(
      tester,
      const MemberProfile(id: 'x', name: 'Name'),
      locale: 'en',
    );
    expect(find.byTooltip('Add to address book'), findsOneWidget);
    await tester.tap(find.byKey(button));
    await tester.pumpAndSettle();
    expect(
      find.text('The contacts app could not be opened. Please try again.'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
  });
  testWidgets('Phone icon opens only the dialer with the released number', (
    tester,
  ) async {
    await show(
      tester,
      const MemberProfile(id: 'x', name: 'Name', phone: '+49 123 4567'),
    );
    expect(find.byTooltip('Anrufen'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('callNearbyContact')));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'dial');
    expect(calls.single.arguments, {'phone': '+49 123 4567'});
  });
  testWidgets('No phone action without a number; revoked profile cannot dial', (
    tester,
  ) async {
    await show(tester, const MemberProfile(id: 'x', name: 'Name'));
    expect(find.byKey(const ValueKey('callNearbyContact')), findsNothing);
    await show(
      tester,
      const MemberProfile(id: 'x', name: 'Name', phone: '+49 123'),
      allowed: () => false,
    );
    await tester.tap(find.byKey(const ValueKey('callNearbyContact')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });
  testWidgets(
    'Released email and mobile offer explicit separate contact actions',
    (tester) async {
      await show(
        tester,
        const MemberProfile(
          id: 'x',
          name: 'Name',
          phone: '+49 1512 3456789',
          email: 'person+contact@example.org',
        ),
      );
      expect(find.byTooltip('E-Mail schreiben'), findsOneWidget);
      expect(find.byTooltip('WhatsApp öffnen'), findsOneWidget);
      expect(find.byTooltip('Signal öffnen'), findsOneWidget);
      expect(calls, isEmpty);
      for (final (key, method, arguments) in [
        (
          'emailNearbyContact',
          'email',
          {'email': 'person+contact@example.org'},
        ),
        ('whatsappNearbyContact', 'whatsapp', {'phone': '+4915123456789'}),
        ('signalNearbyContact', 'signal', {'phone': '+4915123456789'}),
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        expect(calls.last.method, method);
        expect(calls.last.arguments, arguments);
      }
      expect(calls, hasLength(3));
    },
  );
  testWidgets(
    'Missing fields and landlines do not offer inappropriate actions',
    (tester) async {
      for (final profile in [
        const MemberProfile(id: 'x', name: 'Name'),
        const MemberProfile(
          id: 'x',
          name: 'Name',
          phone: '+49 221 1234567',
          email: ' ',
        ),
      ]) {
        await show(tester, profile);
        expect(find.byKey(const ValueKey('emailNearbyContact')), findsNothing);
        expect(
          find.byKey(const ValueKey('whatsappNearbyContact')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('signalNearbyContact')), findsNothing);
      }
      expect(find.byKey(const ValueKey('callNearbyContact')), findsOneWidget);
      expect(find.byKey(button), findsOneWidget);
      expect(calls, isEmpty);
    },
  );
  testWidgets(
    'All new actions check current profile permission before handoff',
    (tester) async {
      var allowed = true;
      await show(
        tester,
        const MemberProfile(
          id: 'x',
          name: 'Name',
          phone: '+49 1512 3456789',
          email: 'person@example.org',
        ),
        allowed: () => allowed,
      );
      allowed = false;
      for (final key in [
        'emailNearbyContact',
        'whatsappNearbyContact',
        'signalNearbyContact',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }
      expect(calls, isEmpty);
    },
  );
  testWidgets('Missing messenger gives its own localized retryable error', (
    tester,
  ) async {
    await show(
      tester,
      const MemberProfile(id: 'x', name: 'Name', phone: '+49 1512 3456789'),
      locale: 'en',
    );
    respond = () async => false;
    await tester.tap(find.byKey(const ValueKey('signalNearbyContact')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Signal could not be opened. Please check that the app is installed.',
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
    respond = () async => true;
    await tester.tap(find.byKey(const ValueKey('whatsappNearbyContact')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Signal could not be opened. Please check that the app is installed.',
      ),
      findsNothing,
    );
    expect(calls.last.method, 'whatsapp');
  });
  testWidgets('Repeated messenger taps produce one handoff while opening', (
    tester,
  ) async {
    final pending = Completer<bool?>();
    respond = () => pending.future;
    await show(
      tester,
      const MemberProfile(id: 'x', name: 'Name', phone: '+49 1512 3456789'),
    );
    await tester.tap(find.byKey(const ValueKey('whatsappNearbyContact')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('whatsappNearbyContact')));
    await tester.tap(find.byKey(const ValueKey('signalNearbyContact')));
    await tester.pump();
    expect(calls, hasLength(1));
    pending.complete(true);
    await tester.pumpAndSettle();
  });
  testWidgets(
    'Five actions wrap within a narrow profile without losing touch targets',
    (tester) async {
      tester.view.physicalSize = const Size(220, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await show(
        tester,
        const MemberProfile(
          id: 'x',
          name: 'Name',
          phone: '+49 1512 3456789',
          email: 'person@example.org',
        ),
      );
      expect(tester.takeException(), isNull);
      for (final key in [
        'callNearbyContact',
        'emailNearbyContact',
        'whatsappNearbyContact',
        'signalNearbyContact',
        'importNearbyContact',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(220));
        expect(rect.width, greaterThanOrEqualTo(48));
        expect(rect.height, greaterThanOrEqualTo(48));
      }
    },
  );
}
