import 'package:bni_app/privacy/privacy_service.dart';

import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/local_connect/self_profile.dart';
import 'package:bni_app/main.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/map/chapter_markers.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/chapter_detail_page.dart';
import 'package:bni_app/members/chapter_directory_controller.dart';
import 'package:bni_app/members/member_directory_widgets.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/members/members_page.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chapter_directory_test.dart';
import 'members_page_test.dart' show signIn;
import 'support/map_fixtures.dart';
import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

Widget page(ChapterDirectoryController controller, {String language = 'de'}) =>
    MaterialApp(
      locale: Locale(language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: ChapterDetailPage(
        chapter: testChapters.chapters.single,
        controller: controller,
      ),
    );

const _ownMapChapter = ChapterMeeting(
  // Deliberately differs from the old API default and the foreign fixture ID.
  id: '98765',
  name: 'Eigenes Testchapter',
  dataComplete: true,
  location: MeetingLocation(
    name: 'Eigener Treffpunkt',
    latitude: 51.16,
    longitude: 10.45,
  ),
);

class _MapProfiles extends FixtureProfiles {
  String account = '1001';
  String chapter = _ownMapChapter.id;

  @override
  Future<AppBaseSession> login(String identifier, String password) async =>
      AppBaseSession(testSessionToken, 'Testkonto', accountId: account);

  @override
  Future<AppBaseSession> currentSession(String token) async =>
      AppBaseSession(token, 'Testkonto', accountId: account);

  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) async {
    reads++;
    return MemberSyncResponse.fromJson({
      ...syncJson(cursor: cursor),
      'account_id': account,
      'chapter': {'id': chapter, 'name': 'Eigenes Testchapter'},
    });
  }
}

Future<void> _showSignedMap(
  WidgetTester tester,
  _MapProfiles profiles,
  FixtureDirectory directory,
  List<ChapterMeeting> chapters,
) async {
  await tester.pumpWidget(
    BniApp(
      initialLocale: const Locale('de'),
      profileApi: profiles,
      privacyService: MemoryPrivacyService(),
      chapterDirectoryApi: directory,
      memberStore: MemoryMemberStore(),
      loginStore: MemoryLoginStore(),
      nearbyApi: FixtureNearbyApi(),
      locationService: FixtureLocation(),
      mapTileProvider: FixtureTiles(),
      chapterSource: FixtureChapters(),
      chapters: chapters,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('accountMenu')));
  await tester.pumpAndSettle();
  await signIn(tester);
  expect(find.byType(MembersPage), findsOneWidget);
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}

Finder _mapPin(ChapterMeeting chapter) => find.byKey(
  ValueKey((
    'chapterMarker',
    (chapter.location!.latitude!, chapter.location!.longitude!),
  )),
);

void main() {
  for (final granted in [false, true]) {
    testWidgets('Own map pin opens My Chapter with grant=$granted', (
      tester,
    ) async {
      final profiles = _MapProfiles();
      final directory = FixtureDirectory()..allowed = granted;
      await _showSignedMap(tester, profiles, directory, [_ownMapChapter]);
      await tester.tap(_mapPin(_ownMapChapter));
      await tester.pumpAndSettle();
      expect(find.byType(MembersPage), findsOneWidget);
      expect(find.text('Mein Chapter'), findsOneWidget);
      expect(find.text('Kim Muster'), findsOneWidget);
      expect(find.byType(ChapterDetailPage), findsNothing);
      expect(directory.reads, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Foreign map pin retains its route with grant=$granted', (
      tester,
    ) async {
      final profiles = _MapProfiles();
      final directory = FixtureDirectory()..allowed = granted;
      final foreign = testChapters.chapters.single;
      await _showSignedMap(tester, profiles, directory, [foreign]);
      await tester.tap(_mapPin(foreign));
      await tester.pumpAndSettle();
      expect(find.byType(MembersPage), findsNothing);
      expect(find.text('Beispielhotel'), findsOneWidget);
      expect(
        find.byType(ChapterDetailPage),
        granted ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(ChapterMeetingDetails),
        granted ? findsNothing : findsOneWidget,
      );
      expect(directory.reads, granted ? [foreign.id] : isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'Shared own/foreign venue keeps both routes with grant=$granted',
      (tester) async {
        final profiles = _MapProfiles();
        final directory = FixtureDirectory()..allowed = granted;
        final foreign = testChapters.chapters.single;
        await _showSignedMap(tester, profiles, directory, [
          _ownMapChapter,
          foreign,
        ]);
        await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(ListTile, _ownMapChapter.name),
          findsOneWidget,
        );
        expect(find.widgetWithText(ListTile, foreign.name), findsOneWidget);
        await tester.tap(find.widgetWithText(ListTile, _ownMapChapter.name));
        await tester.pumpAndSettle();
        expect(find.byType(MembersPage), findsOneWidget);
        expect(find.byType(ChapterDetailPage), findsNothing);
        expect(directory.reads, isEmpty);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, foreign.name));
        await tester.pumpAndSettle();
        expect(find.byType(MembersPage), findsNothing);
        expect(
          find.byType(ChapterDetailPage),
          granted ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(ChapterMeetingDetails),
          granted ? findsNothing : findsOneWidget,
        );
        expect(directory.reads, granted ? [foreign.id] : isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('Account switch cannot reuse the previous own Chapter route', (
    tester,
  ) async {
    final profiles = _MapProfiles();
    final directory = FixtureDirectory()..allowed = false;
    final nextOwn = ChapterMeeting(
      id: '87654',
      name: 'Neues eigenes Testchapter',
      dataComplete: true,
      location: _ownMapChapter.location,
    );
    await _showSignedMap(tester, profiles, directory, [
      _ownMapChapter,
      nextOwn,
    ]);
    await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, _ownMapChapter.name));
    await tester.pumpAndSettle();
    final owner = tester
        .widget<MembersPage>(find.byType(MembersPage))
        .controller;
    expect(owner.snapshot!.chapterId, _ownMapChapter.id);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    // Keep an already-open choice visible while the underlying account changes.
    await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
    await tester.pumpAndSettle();
    await owner.logout();
    profiles.account = '1002';
    profiles.chapter = nextOwn.id;
    directory.account = profiles.account;
    await owner.login('synthetic', 'synthetic', loadMembers: true);
    await tester.pumpAndSettle();
    expect(owner.snapshot!.accountId, '1002');
    expect(owner.snapshot!.chapterId, nextOwn.id);
    await tester.tap(find.widgetWithText(ListTile, _ownMapChapter.name));
    await tester.pumpAndSettle();
    expect(find.byType(MembersPage), findsNothing);
    expect(find.byType(ChapterDetailPage), findsNothing);
    expect(find.byType(ChapterMeetingDetails), findsOneWidget);
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, nextOwn.name));
    await tester.pumpAndSettle();
    expect(find.byType(MembersPage), findsOneWidget);
    expect(directory.reads, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Restored own profile routes home before the own roster is loaded',
    (tester) async {
      final profiles = _MapProfiles();
      final directory = FixtureDirectory()..allowed = false;
      final store = MemoryMemberStore()
        ..value = jsonEncode({
          'version': 1,
          'server': 'https://${AppBaseProfileApi.host}',
          'session': {
            'token': testSessionToken,
            'name': 'Testkonto',
            'account_id': '1001',
          },
          'snapshot': null,
          'last_sync_at': null,
          'self_profile': SelfProfile(
            '1001',
            'synthetic-kim',
            const LocalCard(name: 'Kim Muster', chapter: 'Eigenes Testchapter'),
            chapterId: _ownMapChapter.id,
          ).toStored(),
        });
      await tester.pumpWidget(
        BniApp(
          initialLocale: const Locale('de'),
          profileApi: profiles,
          privacyService: MemoryPrivacyService(),
          chapterDirectoryApi: directory,
          memberStore: store,
          loginStore: MemoryLoginStore(),
          nearbyApi: FixtureNearbyApi(),
          locationService: FixtureLocation(),
          mapTileProvider: FixtureTiles(),
          chapterSource: FixtureChapters(),
          chapters: const [_ownMapChapter],
        ),
      );
      await tester.pumpAndSettle();
      expect(profiles.reads, 0);
      expect(find.byKey(const ValueKey('membersMenu')), findsOneWidget);
      await tester.tap(_mapPin(_ownMapChapter));
      await tester.pumpAndSettle();
      expect(find.byType(MembersPage), findsOneWidget);
      expect(find.byType(ChapterDetailPage), findsNothing);
      expect(profiles.reads, 1);
      expect(directory.reads, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final language in ['de', 'en']) {
    testWidgets(
      '$language: Public meeting info and shared member cards/details coexist',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final owner = await signedOwner(loadMembers: true);
        final own = owner.snapshot;
        final api = FixtureDirectory();
        final controller = ChapterDirectoryController(
          owner,
          api,
          automaticPolling: false,
        );
        await controller.refresh();
        await tester.pumpWidget(page(controller, language: language));
        await tester.pumpAndSettle();
        expect(find.text('Beispielhotel'), findsOneWidget);
        expect(find.text('Beispielchapter'), findsOneWidget);
        expect(find.byType(MemberGridSliver), findsOneWidget);
        expect(find.byKey(ValueKey('member-$foreignMember')), findsOneWidget);
        expect(find.text('Fremde Testperson'), findsOneWidget);
        expect(owner.snapshot, same(own));
        await tester.ensureVisible(
          find.byKey(ValueKey('member-$foreignMember')),
        );
        await tester.tap(find.byKey(ValueKey('member-$foreignMember')));
        await tester.pumpAndSettle();
        expect(find.byType(MemberProfileDetails), findsOneWidget);
        expect(
          find.text(language == 'de' ? 'Profil' : 'Profile'),
          findsOneWidget,
        );
        expect(find.text('Gestaltung'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(MemberGridSliver), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('memberSearch')),
          'absent',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('member-$foreignMember')), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
        owner.dispose();
      },
    );
  }

  testWidgets(
    'Grant revocation removes open profile and retains public meeting details',
    (tester) async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await tester.pumpWidget(page(controller));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(ValueKey('member-$foreignMember')));
      await tester.tap(find.byKey(ValueKey('member-$foreignMember')));
      await tester.pumpAndSettle();
      expect(find.byType(MemberProfileDetails), findsOneWidget);
      final authorizedMember = controller.snapshot!.members.members.first;
      expect(controller.canUseProfile(authorizedMember), isTrue);
      api.allowed = false;
      api.revision = 2;
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.byType(MemberProfileDetails), findsNothing);
      expect(controller.canUseProfile(authorizedMember), isFalse);
      expect(find.text('Fremde Testperson'), findsNothing);
      expect(find.text('Beispielhotel'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chapterMembersUnavailable')),
        findsOneWidget,
      );
      expect(owner.authenticated, true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      owner.dispose();
    },
  );

  testWidgets(
    'Chapter export 403 renders translated hint without losing public info',
    (tester) async {
      final owner = await signedOwner();
      final api = FixtureDirectory()
        ..memberFailure = const ProfileException(ProfileFailure.forbidden);
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await tester.pumpWidget(page(controller));
      await tester.pumpAndSettle();
      expect(find.text('Beispielhotel'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chapterMembersUnavailable')),
        findsOneWidget,
      );
      expect(find.byType(MemberGridSliver), findsNothing);
      expect(owner.authenticated, true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      owner.dispose();
    },
  );

  testWidgets(
    'Granted map pin opens Chapter page; co-located pins first choose Chapter',
    (tester) async {
      final profiles = FixtureProfiles();
      final api = FixtureDirectory();
      await tester.pumpWidget(
        BniApp(
          initialLocale: const Locale('de'),
          profileApi: profiles,
          privacyService: MemoryPrivacyService(),
          chapterDirectoryApi: api,
          memberStore: MemoryMemberStore(),
          loginStore: MemoryLoginStore(),
          nearbyApi: FixtureNearbyApi(),
          locationService: FixtureLocation(),
          mapTileProvider: FixtureTiles(),
          chapterSource: FixtureChapters(),
          chapters: [
            testChapters.chapters.single,
            ChapterMeeting(
              id: '67890',
              name: 'Zweites Chapter',
              dataComplete: true,
              location: testChapters.chapters.single.location,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('accountMenu')));
      await tester.pumpAndSettle();
      await signIn(tester);
      expect(
        profiles.reads,
        1,
      ); // The own roster was just fetched for the account portrait.
      final ownReads = profiles.reads;
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('2 Chapter an diesem Treffpunkt'));
      await tester.pumpAndSettle();
      expect(find.byType(ChapterDetailPage), findsNothing);
      await tester.tap(find.widgetWithText(ListTile, 'Zweites Chapter'));
      await tester.pumpAndSettle();
      expect(find.byType(ChapterDetailPage), findsOneWidget);
      expect(api.reads, ['67890']);
      expect(profiles.reads, ownReads);
      expect(find.text('Zweites Chapter'), findsOneWidget);
      expect(find.text('Beispielhotel'), findsOneWidget);
      await tester.ensureVisible(find.byKey(ValueKey('member-$foreignMember')));
      await tester.tap(find.byKey(ValueKey('member-$foreignMember')));
      await tester.pumpAndSettle();
      expect(find.byType(MemberProfileDetails), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('membersMenu')));
      await tester.pumpAndSettle();
      expect(find.text('Kim Muster'), findsOneWidget);
      expect(find.text('Fremde Testperson'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
