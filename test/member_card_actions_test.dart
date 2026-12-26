import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/member_directory_widgets.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:bni_app/nearby/contact_import_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

const contact = MemberProfile(
  id: 'synthetic-contact',
  name: 'Alex Beispiel',
  category: 'Beratung',
  phone: '+4915123456789',
  email: 'alex@example.org',
  country: 'DE',
);

void main() {
  late List<MethodCall> calls;
  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, (call) async {
          calls.add(call);
          return true;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ContactImportButton.channel, null),
  );

  Future<void> show(
    WidgetTester tester,
    List<MemberProfile> members, {
    double width = 360,
    double scale = 1,
    bool Function(MemberProfile)? allowed,
    ValueChanged<MemberProfile>? selected,
  }) async {
    tester.view.physicalSize = Size(width, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              MemberGridSliver(
                members: members,
                onSelected: selected ?? (_) {},
                loadPhoto: (_) async => null,
                canUseMember: allowed ?? (_) => true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Chapter card has the shared actions below its name; actions do not open details',
    (tester) async {
      var selections = 0;
      await show(tester, [contact], selected: (_) => selections++);
      final bar = find.byKey(const ValueKey('memberActions-synthetic-contact'));
      expect(
        tester.getRect(bar).top,
        greaterThan(tester.getRect(find.text(contact.name)).bottom),
      );
      expect(
        tester.getRect(bar).bottom,
        lessThan(tester.getRect(find.text('Beratung')).top),
      );
      expect(find.byKey(const ValueKey('callNearbyContact')), findsOneWidget);
      expect(find.byKey(const ValueKey('emailNearbyContact')), findsOneWidget);
      expect(find.text('alex@example.org'), findsOneWidget);
      expect(find.byKey(const ValueKey('signalNearbyContact')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('whatsappNearbyContact')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('callNearbyContact')));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'dial');
      expect(calls.single.arguments, {'phone': contact.phone});
      expect(selections, 0);
      await tester.ensureVisible(
        find.byKey(const ValueKey('importNearbyContact')),
      );
      await tester.tap(find.byKey(const ValueKey('importNearbyContact')));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'insert');
      expect((calls.last.arguments as Map)['name'], contact.name);
      expect(selections, 0);
      await tester.tap(find.text(contact.name));
      await tester.pumpAndSettle();
      expect(selections, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Missing contact fields hide actions and revoked cards cannot hand off data',
    (tester) async {
      await show(tester, [
        const MemberProfile(id: 'no-fields', name: 'Kim Muster'),
      ], allowed: (_) => false);
      expect(find.byKey(const ValueKey('callNearbyContact')), findsNothing);
      expect(find.byKey(const ValueKey('emailNearbyContact')), findsNothing);
      expect(find.byKey(const ValueKey('signalNearbyContact')), findsNothing);
      expect(find.byKey(const ValueKey('whatsappNearbyContact')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('importNearbyContact')));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'Narrow and enlarged-text chapter cards retain accessible actions without overflow',
    (tester) async {
      for (final (width, scale) in [
        (320.0, 1.0),
        (360.0, 1.0),
        (360.0, 2.0),
        (800.0, 1.0),
      ]) {
        await show(tester, [contact], width: width, scale: scale);
        await tester.ensureVisible(
          find.byKey(const ValueKey('importNearbyContact')),
        );
        expect(tester.takeException(), isNull);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('importNearbyContact')))
              .width,
          greaterThanOrEqualTo(40),
        );
      }
    },
  );

  test('Roster action access follows the current authorized account and exact profile', () async {
    final controller = MembersController(FixtureProfiles());
    await controller.login('a', 'p');
    final member = controller.snapshot!.members.first;
    expect(controller.canUseProfile(member), isTrue);
    expect(
      controller.canUseProfile(MemberProfile(id: member.id, name: member.name)),
      isFalse,
    );
    await controller.logout();
    expect(controller.canUseProfile(member), isFalse);
    controller.dispose();
  });
}
