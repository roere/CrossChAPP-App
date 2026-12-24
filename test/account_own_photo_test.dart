import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/local_connect/local_card.dart';
import 'package:bni_app/local_connect/self_profile.dart';
import 'package:bni_app/members/account_page.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/login_store.dart';
import 'package:bni_app/members/member_photo.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
const own = SelfProfile(
  '1001',
  'synthetic-kim',
  LocalCard(
    name: 'Kim Muster',
    chapter: 'Beispielchapter',
    company: 'Musterunternehmen',
  ),
  chapterId: '44628',
);

class OwnApi implements SelfProfileApi {
  int reads = 0;
  SelfProfile value = own;
  Completer<SelfProfile>? pending;
  @override
  Future<SelfProfile> read(AppBaseSession session) async {
    reads++;
    return pending == null ? value : pending!.future;
  }
}

class PortraitApi extends FixtureProfiles {
  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) async {
    reads++;
    if (readFailure case final failure?) throw ProfileException(failure);
    final json = syncJson(cursor: cursor);
    for (final row in json['upserts'] as List) {
      row['photo_url'] = 'https://example.org/${row['id']}.png';
      row['full_name'] = 'Kim Muster';
    }
    return MemberSyncResponse.fromJson(json);
  }
}

class PhotoLoader extends ProfilePhotoLoader {
  int reads = 0;
  @override
  Future<Uint8List?> load(String url) async {
    reads++;
    return png;
  }
}

Future<MembersController> signedIn(
  MemberStore store,
  PortraitApi api,
  PhotoLoader photos,
) async {
  final controller = MembersController(api, store: store, photoLoader: photos);
  await controller.login('synthetic', 'test-input', loadMembers: false);
  return controller;
}

Future<void> showAccount(
  WidgetTester tester,
  MembersController controller, {
  Future<void> Function()? load,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('de'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: AccountPage(
        controller: controller,
        loginStore: MemoryLoginStore(),
        onOpenChapter: () {},
        loadOwnProfile: load,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Widget photoApp(Widget child) => MaterialApp(
  locale: const Locale('de'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(body: child),
);
void main() {
  test('Canonical ownership selects the own portrait among identical names and persists it offline', () async {
    final store = MemoryMemberStore(),
        api = PortraitApi(),
        photos = PhotoLoader(),
        self = OwnApi();
    var controller = await signedIn(store, api, photos);
    await controller.loadOwnProfile(self);
    expect(controller.ownMember?.id, 'synthetic-kim');
    expect(
      photos.reads,
      1,
    ); // Only the own image is fetched on the account page.
    expect(
      controller.ownMember?.photoUrl,
      'https://example.org/synthetic-kim.png',
    );
    expect(await controller.loadPhoto(controller.ownMember!), png);
    final downloads = photos.reads;
    controller.dispose();
    final offline = PortraitApi()..readFailure = ProfileFailure.network;
    controller = MembersController(offline, store: store, photoLoader: photos);
    await controller.restore();
    expect(controller.offline, isTrue);
    await controller.loadOwnProfile(self);
    expect(self.reads, 1);
    expect(await controller.loadPhoto(controller.ownMember!), png);
    expect(photos.reads, downloads);
    await controller.logout();
    expect(store.photos, isEmpty);
    expect(controller.ownMember, isNull);
    controller.dispose();
  });
  test(
    'Late own profile after logout cannot restore ownership or cached images',
    () async {
      final store = MemoryMemberStore(),
          api = PortraitApi(),
          photos = PhotoLoader(),
          self = OwnApi()..pending = Completer<SelfProfile>();
      final controller = await signedIn(store, api, photos);
      final loading = controller.loadOwnProfile(self);
      for (var i = 0; i < 20 && self.reads == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(self.reads, 1);
      await controller.logout();
      self.pending!.complete(own);
      await loading;
      expect(controller.ownMember, isNull);
      expect(store.value, isNull);
      expect(store.photos, isEmpty);
      controller.dispose();
    },
  );
  test('Wrong-account and wrong-chapter bindings never choose a same-name portrait', () async {
    final controller = await signedIn(
      MemoryMemberStore(),
      PortraitApi(),
      PhotoLoader(),
    );
    final self = OwnApi()
      ..value = const SelfProfile(
        '1002',
        'synthetic-kim',
        LocalCard(name: 'Kim Muster', chapter: 'Beispielchapter'),
        chapterId: '44628',
      );
    await controller.loadOwnProfile(self);
    expect(controller.ownMember, isNull);
    self.value = const SelfProfile(
      '1001',
      'synthetic-kim',
      LocalCard(name: 'Kim Muster', chapter: 'Anderes Chapter'),
      chapterId: 'other',
    );
    await controller.loadOwnProfile(self);
    expect(controller.ownMember, isNull);
    controller.dispose();
  });
  testWidgets(
    'Account shows only a bold name above the cached own photo and loads once',
    (tester) async {
      final controller = await signedIn(
        MemoryMemberStore(),
        PortraitApi(),
        PhotoLoader(),
      );
      addTearDown(controller.dispose);
      final self = OwnApi();
      await showAccount(
        tester,
        controller,
        load: () => controller.loadOwnProfile(self),
      );
      final name = find.byKey(const ValueKey('accountName'));
      expect((tester.widget<Text>(name)).data, 'Testkonto');
      expect(tester.widget<Text>(name).style?.fontWeight, FontWeight.bold);
      expect(find.textContaining('Angemeldet als'), findsNothing);
      final photo = find.byKey(
        const ValueKey('accountPhoto-1001-synthetic-kim'),
      );
      expect(
        tester.getTopLeft(photo).dy,
        greaterThan(tester.getBottomLeft(name).dy),
      );
      expect(
        find.descendant(of: photo, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(self.reads, 1);
      await tester.pump();
      expect(self.reads, 1);
      await controller.logout();
      await tester.pumpAndSettle();
      expect(find.byType(MemberPhoto), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Received image bytes take precedence over a redundant URL without any download',
    (tester) async {
      final loader = PhotoLoader();
      await tester.pumpWidget(
        photoApp(
          SizedBox(
            width: 192,
            height: 192,
            child: MemberPhoto(
              url: 'https://example.org/redundant.png',
              bytes: png,
              loader: loader,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(loader.reads, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'An attachment without URL renders directly; URL-only portraits still download',
    (tester) async {
      final loader = PhotoLoader();
      await tester.pumpWidget(
        photoApp(MemberPhoto(url: null, bytes: png, loader: loader)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(loader.reads, 0);
      await tester.pumpWidget(
        photoApp(
          MemberPhoto(url: 'https://example.org/fallback.png', loader: loader),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(loader.reads, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
