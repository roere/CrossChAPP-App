import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/member_directory_widgets.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Foreign profile hides blank fields and their headings, preserving filled contact fields',
    (tester) async {
      const member = MemberProfile(
        id: 'synthetic',
        name: 'Kim Muster',
        company: '  ',
        category: '',
        phone: '+4915123456789',
        email: 'kim@example.test',
        description: '\n',
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(body: MemberProfileDetails(member: member)),
        ),
      );
      await tester.pumpAndSettle();
      final s = AppLocalizations(const Locale('de'));
      for (final label in [
        s.memberCompany,
        s.memberCategory,
        s.memberDescription,
        s.memberAddress,
        s.memberWebsite,
        s.memberProfileUrl,
      ]) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text(s.memberPhone), findsOneWidget);
      expect(find.text(member.phone!), findsOneWidget);
      expect(find.text(member.email!), findsOneWidget);
      expect(find.text(s.profileNotSet), findsNothing);
      expect(find.text(s.memberCategoryMissing), findsNothing);
    },
  );

  testWidgets(
    'Foreign chapter cards omit unfilled category and email placeholders',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                MemberGridSliver(
                  members: const [
                    MemberProfile(id: 'synthetic', name: 'Kim Muster'),
                  ],
                  onSelected: (_) {},
                  loadPhoto: (_) async => null,
                  canUseMember: (_) => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final s = AppLocalizations(const Locale('de'));
      expect(find.text('Kim Muster'), findsOneWidget);
      expect(find.text(s.profileEmailMissing), findsNothing);
      expect(find.text(s.memberCategoryMissing), findsNothing);
    },
  );
}
