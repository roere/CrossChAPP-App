import 'dart:async';
import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/members/chapter_detail_page.dart';
import 'package:bni_app/members/chapter_directory_api.dart';
import 'package:bni_app/members/chapter_directory_controller.dart';
import 'package:bni_app/members/member_photo.dart';
import 'package:bni_app/members/member_directory_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chapter_directory_test.dart'
    show
        FixtureDirectory,
        capabilitiesJson,
        directoryJson,
        foreignChapter,
        foreignMember,
        signedOwner;
import 'support/nearby_fixtures.dart';

const _url = 'https://example.org/public-photo.png';
final _firstImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
// Distinct buffers let the widget assertions identify which successful loader
// result is displayed, while both remain valid, synthetic one-pixel PNGs.
final _secondImage = Uint8List.fromList(_firstImage);

class _PhotoDirectory extends FixtureDirectory {
  _PhotoDirectory() {
    photo = _url;
    pendingMembers = (chapter) async => ChapterDirectorySnapshot.fromJson({
      ...directoryJson(
        chapter: chapter,
        account: account,
        revision: revision,
        photo: photo,
      ),
      'snapshot_id': snapshotId,
    }, chapterId: chapter);
  }
  String snapshotId = 'snapshot-${'b' * 64}';
}

class _PendingPhotos extends ProfilePhotoLoader {
  final requests = <Completer<Uint8List?>>[];
  @override
  Future<Uint8List?> load(String url) {
    expect(url, _url);
    final request = Completer<Uint8List?>();
    requests.add(request);
    return request.future;
  }
}

class _ImmediatePhotos extends ProfilePhotoLoader {
  _ImmediatePhotos(this.results);
  final List<Uint8List?> results;
  int calls = 0;
  @override
  Future<Uint8List?> load(String url) async {
    expect(url, _url);
    return results[calls++];
  }
}

Widget _page(ChapterDirectoryController controller) => MaterialApp(
  theme: ThemeData(splashFactory: NoSplash.splashFactory),
  locale: const Locale('de'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: ChapterDetailPage(
    chapter: const ChapterMeeting(
      id: foreignChapter,
      name: 'Synthetisches Chapter',
    ),
    controller: controller,
  ),
);

Uint8List _displayedImage(WidgetTester tester) {
  final image = tester.widget<Image>(find.byType(Image));
  final resized = image.image as ResizeImage;
  return (resized.imageProvider as MemoryImage).bytes;
}

void main() {
  for (final reopen in [false, true]) {
    test(
      '${reopen ? 'Reopening invalidates' : 'Refreshing preserves'} a pending authorized photo',
      () async {
        final owner = await signedOwner();
        final api = _PhotoDirectory();
        final photos = _PendingPhotos();
        final controller = ChapterDirectoryController(
          owner,
          api,
          photoLoader: photos,
          automaticPolling: false,
        );
        addTearDown(owner.dispose);
        addTearDown(controller.dispose);
        await controller.refresh();
        await controller.openChapter(foreignChapter);
        final old = controller.loadPhoto(
          controller.snapshot!.members.members.single,
        );
        if (reopen) {
          controller.closeChapter();
          await controller.openChapter(foreignChapter);
        } else {
          await controller.refresh();
        }
        final fresh = controller.loadPhoto(
          controller.snapshot!.members.members.single,
        );
        final calls = photos.requests.length;
        for (var index = 0; index < photos.requests.length; index++) {
          photos.requests[index].complete(
            index == 0 ? _firstImage : _secondImage,
          );
        }
        final oldBytes = await old;
        final freshBytes = await fresh;
        expect(calls, reopen ? 2 : 1);
        expect(oldBytes, reopen ? isNull : same(_firstImage));
        expect(freshBytes, same(reopen ? _secondImage : _firstImage));
      },
    );
  }

  testWidgets(
    'Poll 35 seconds after opening preserves cards, photos, search, scroll and selected profile',
    (tester) async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _ImmediatePhotos([_firstImage]);
      final clock = FakeNearbyClock();
      final controller = ChapterDirectoryController(
        owner,
        api,
        clock: clock,
        photoLoader: photos,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      clock.advance(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(_page(controller));
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('member-$foreignMember'));
      final search = find.byKey(const ValueKey('memberSearch'));
      await tester.enterText(search, 'Fremde');
      tester.testTextInput.hide();
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      final cardElement = tester.element(card);
      final photoState = tester.state(find.byType(MemberPhoto));
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final offset = scroll.position.pixels;
      final old = controller.snapshot;
      final revision = controller.photoRevision;
      final capabilities = Completer<AppCapabilities>();
      final roster = Completer<ChapterDirectorySnapshot>();
      api.pendingCapabilities = () => capabilities.future;
      api.pendingMembers = (_) => roster.future;
      clock.advance(const Duration(seconds: 35));
      await tester.pump(const Duration(seconds: 35));
      expect(controller.busy, isTrue);
      expect(controller.snapshot, same(old));
      expect(controller.photoRevision, revision);
      expect(tester.element(card), same(cardElement));
      expect(tester.state(find.byType(MemberPhoto)), same(photoState));
      expect(_displayedImage(tester), same(_firstImage));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.widget<TextField>(search).controller!.text, 'Fremde');
      expect(scroll.position.pixels, offset);
      capabilities.complete(AppCapabilities.fromJson(capabilitiesJson()));
      await tester.pump();
      expect(tester.element(card), same(cardElement));
      roster.complete(
        ChapterDirectorySnapshot.fromJson(
          directoryJson(photo: _url),
          chapterId: foreignChapter,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.element(card), same(cardElement));
      expect(tester.state(find.byType(MemberPhoto)), same(photoState));
      expect(scroll.position.pixels, offset);
      expect(photos.calls, 1);
      await tester.tap(card);
      await tester.pumpAndSettle();
      final details = tester.element(find.byType(MemberProfileDetails));
      final next = Completer<AppCapabilities>();
      api.pendingCapabilities = () => next.future;
      final refresh = controller.refresh();
      await tester.pump();
      expect(tester.element(find.byType(MemberProfileDetails)), same(details));
      expect(_displayedImage(tester), same(_firstImage));
      next.complete(AppCapabilities.fromJson(capabilitiesJson()));
      await refresh;
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(MemberProfileDetails)), same(details));
      expect(photos.calls, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'A delayed or failed replacement retains the photo and later retries only the missing bytes',
    (tester) async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _PendingPhotos();
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(_page(controller));
      await tester.pumpAndSettle();
      photos.requests.single.complete(_firstImage);
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(MemberPhoto));
      api.snapshotId = 'snapshot-${'c' * 64}';
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(photos.requests, hasLength(2));
      expect(tester.state(find.byType(MemberPhoto)), same(state));
      expect(_displayedImage(tester), same(_firstImage));
      photos.requests[1].complete(null);
      await tester.pumpAndSettle();
      expect(_displayedImage(tester), same(_firstImage));
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(photos.requests, hasLength(3));
      expect(_displayedImage(tester), same(_firstImage));
      photos.requests[2].complete(_secondImage);
      await tester.pumpAndSettle();
      expect(_displayedImage(tester), same(_secondImage));
      expect(tester.state(find.byType(MemberPhoto)), same(state));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'Unchanged snapshots reuse authorized completed photo bytes after refresh',
    () async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _ImmediatePhotos([_firstImage]);
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      expect(
        await controller.loadPhoto(controller.snapshot!.members.members.single),
        same(_firstImage),
      );
      await controller.refresh();
      expect(
        await controller.loadPhoto(controller.snapshot!.members.members.single),
        same(_firstImage),
      );
      expect(photos.calls, 1);
    },
  );

  test(
    'A changed snapshot rejects an older pending photo at the same URL',
    () async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _PendingPhotos();
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.openChapter(foreignChapter);
      final old = controller.loadPhoto(
        controller.snapshot!.members.members.single,
      );
      api.snapshotId = 'snapshot-${'c' * 64}';
      await controller.refresh();
      final fresh = controller.loadPhoto(
        controller.snapshot!.members.members.single,
      );
      expect(photos.requests, hasLength(2));
      photos.requests[0].complete(_firstImage);
      expect(await old, isNull);
      photos.requests[1].complete(_secondImage);
      expect(await fresh, same(_secondImage));
    },
  );

  testWidgets(
    'A removed photo URL clears the displayed image without another image request',
    (tester) async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _ImmediatePhotos([_firstImage]);
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await tester.pumpWidget(_page(controller));
      await tester.pumpAndSettle();
      expect(_displayedImage(tester), same(_firstImage));
      api.photo = null;
      api.snapshotId = 'snapshot-${'c' * 64}';
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.byType(MemberPhoto), findsOneWidget);
      expect(photos.calls, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'A new snapshot refreshes a visible photo at the same URL without an intermediate frame',
    (tester) async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _ImmediatePhotos([_firstImage, _secondImage]);
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(_page(controller));
      await tester.pumpAndSettle();
      expect(_displayedImage(tester), same(_firstImage));
      expect(photos.calls, 1);
      api.snapshotId = 'snapshot-${'c' * 64}';
      // Both mocked responses settle before a rendered frame can remove/recreate
      // the existing card. Updating only a loader closure must not strand it.
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(photos.calls, 2);
      expect(_displayedImage(tester), same(_secondImage));
      await tester.enterText(
        find.byKey(const ValueKey('memberSearch')),
        'Fremde',
      );
      await tester.pumpAndSettle();
      expect(
        photos.calls,
        2,
        reason: 'A normal rebuild does not restart a photo.',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Refreshing the same snapshot retries a failed visible photo without an intermediate frame',
    (tester) async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _ImmediatePhotos([null, _secondImage]);
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(_page(controller));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(photos.calls, 1);
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(photos.calls, 2);
      expect(_displayedImage(tester), same(_secondImage));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Revoking access removes visible photo widgets and rejects a late image',
    (tester) async {
      final owner = await signedOwner();
      final api = _PhotoDirectory();
      final photos = _PendingPhotos();
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photos,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(_page(controller));
      await tester.pumpAndSettle();
      expect(find.byType(MemberPhoto), findsOneWidget);
      expect(photos.requests, hasLength(1));
      api.allowed = false;
      api.revision = 2;
      await controller.refresh();
      photos.requests.single.complete(_firstImage);
      await tester.pumpAndSettle();
      expect(find.byType(MemberPhoto), findsNothing);
      expect(find.byType(Image), findsNothing);
      expect(controller.snapshot, isNull);
      expect(owner.authenticated, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
