import 'dart:async';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/chapter_contact_export.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/nearby/contact_import_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'members_page_test.dart' show openAccount, signIn;
import 'support/members_fixtures.dart';

void main() {
  late List<MethodCall> calls;
  String? result;
  setUp(() {
    calls = [];
    result = 'saved';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, (call) async {
          calls.add(call);
          return result;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, null),
  );

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.ensureVisible(
      find.byKey(const ValueKey('exportChapterContacts')),
    );
    await tester.tap(find.byKey(const ValueKey('exportChapterContacts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pump();
  }

  Future<void> show(
    WidgetTester tester, {
    List<MemberProfile> members = const [
      MemberProfile(id: 'a', name: 'Alex Beispiel'),
    ],
    bool Function()? allowed,
    Future<Uint8List?> Function(MemberProfile)? photo,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ChapterContactExport(
            chapterName: 'Beispielchapter',
            members: members,
            isAllowed: allowed ?? () => true,
            loadPhoto: photo ?? (_) async => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Real chapter heading exports the entire roster despite a search filter',
    (tester) async {
      await openAccount(tester, FixtureProfiles());
      await signIn(tester);
      await tester.enterText(find.byKey(const ValueKey('memberSearch')), 'Kim');
      await tester.pumpAndSettle();
      expect(find.text('Alex Beispiel'), findsNothing);
      await choose(tester, 'Alle Mitglieder ins Adressbuch übernehmen');
      await tester.pumpAndSettle();
      final call = calls.single;
      expect(call.method, 'exportChapter');
      final data = call.arguments as Map;
      expect(data.keys.toSet(), {'chapterName', 'mode', 'contacts'});
      expect(data['chapterName'], 'Beispielchapter');
      expect(data['mode'], 'import');
      final contacts = data['contacts'] as List;
      expect(contacts.map((c) => (c as Map)['name']).toSet(), {
        'Alex Beispiel',
        'Kim Muster',
      });
      for (final contact in contacts.cast<Map>()) {
        expect(contact.keys.toSet(), {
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
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Saving uses one file payload; photo failures retain every contact',
    (tester) async {
      var photos = 0;
      await show(
        tester,
        members: const [
          MemberProfile(
            id: 'a',
            name: 'Alex Beispiel',
            photoUrl: 'https://example.org/a.jpg',
          ),
          MemberProfile(id: 'b', name: 'Kim Muster', email: 'kim@example.org'),
        ],
        photo: (_) async {
          photos++;
          throw StateError('offline');
        },
      );
      await choose(tester, 'Als Kontaktdatei speichern (.vcf)');
      await tester.pumpAndSettle();
      expect(photos, 1);
      expect((calls.single.arguments as Map)['mode'], 'save');
      expect(((calls.single.arguments as Map)['contacts'] as List).length, 2);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('Revocation while loading a photo prevents the native handoff', (
    tester,
  ) async {
    var allowed = true;
    final photo = Completer<Uint8List?>();
    await show(
      tester,
      members: const [
        MemberProfile(
          id: 'a',
          name: 'Alex',
          photoUrl: 'https://example.org/a.jpg',
        ),
      ],
      allowed: () => allowed,
      photo: (_) => photo.future,
    );
    await choose(tester, 'Als Kontaktdatei speichern (.vcf)');
    allowed = false;
    photo.complete(Uint8List.fromList([1, 2]));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  });

  testWidgets(
    'Cancellation is quiet, native failure is localized, empty chapters disable export',
    (tester) async {
      result = 'cancelled';
      await show(tester);
      await choose(tester, 'Als Kontaktdatei speichern (.vcf)');
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      result = null;
      await choose(tester, 'Als Kontaktdatei speichern (.vcf)');
      await tester.pumpAndSettle();
      expect(
        find.text('Die Chapter-Kontakte konnten nicht exportiert werden.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await show(tester, members: []);
      final popup = tester.widget<PopupMenuButton<String>>(
        find.byKey(const ValueKey('exportChapterContacts')),
      );
      expect(popup.enabled, isFalse);
    },
  );
}
