import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/chapter_directory_api.dart';
import 'package:bni_app/members/chapter_directory_controller.dart';
import 'package:bni_app/members/member_photo.dart';
import 'package:bni_app/members/member_store.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/members/members_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/members_fixtures.dart';
import 'support/nearby_fixtures.dart';

const foreignChapter = '12345';
final foreignMember = 'a' * 64;
Map<String, dynamic> capabilitiesJson({
  bool allowed = true,
  int revision = 1,
  String account = '1001',
}) => {
  'ok': true,
  'schema_version': 1,
  'generated_at': '2026-12-20T12:00:00.000000Z',
  'account_id': account,
  'chapter_members_allowed': allowed,
  'grant_revision': revision,
};
Map<String, dynamic> directoryJson({
  String chapter = foreignChapter,
  String account = '1001',
  int revision = 1,
  String? photo,
}) => {
  ...profileJson(),
  'generated_at': '2026-12-20T12:00:00.000000Z',
  'snapshot_id': 'snapshot-${'b' * 64}',
  'account_id': account,
  'grant_revision': revision,
  'chapter': <String, dynamic>{'id': chapter, 'name': 'Anderes Chapter'},
  'count': 1,
  'members': [
    <String, dynamic>{
      for (final key in profileFields) key: null,
      'id': foreignMember,
      'full_name': 'Fremde Testperson',
      'category': 'Gestaltung',
      'photo_url': photo,
    },
  ],
};

class FixtureDirectory implements ChapterDirectoryApi {
  bool allowed = true;
  int revision = 1;
  String account = '1001';
  int checks = 0;
  final List<String> reads = [];
  ProfileException? capabilityFailure, memberFailure;
  Future<AppCapabilities> Function()? pendingCapabilities;
  Future<ChapterDirectorySnapshot> Function(String)? pendingMembers;
  String? photo;
  @override
  Future<AppCapabilities> capabilities(String token) async {
    checks++;
    if (pendingCapabilities case final pending?) return pending();
    if (capabilityFailure case final failure?) throw failure;
    return AppCapabilities.fromJson(
      capabilitiesJson(allowed: allowed, revision: revision, account: account),
    );
  }

  @override
  Future<ChapterDirectorySnapshot> members(String token, String chapter) async {
    reads.add(chapter);
    if (pendingMembers case final pending?) return pending(chapter);
    if (memberFailure case final failure?) throw failure;
    return ChapterDirectorySnapshot.fromJson(
      directoryJson(
        chapter: chapter,
        account: account,
        revision: revision,
        photo: photo,
      ),
      chapterId: chapter,
    );
  }
}

class SwitchingProfiles extends FixtureProfiles {
  String account = '1001';
  @override
  Future<AppBaseSession> login(String identifier, String password) async =>
      AppBaseSession(testSessionToken, 'Testkonto', accountId: account);
}

class PendingPhoto extends ProfilePhotoLoader {
  final result = Completer<Uint8List?>();
  int calls = 0;
  @override
  Future<Uint8List?> load(String url) {
    calls++;
    return result.future;
  }
}

Future<MembersController> signedOwner({
  FixtureProfiles? profiles,
  MemoryMemberStore? store,
  bool loadMembers = false,
}) async {
  final owner = MembersController(
    profiles ?? FixtureProfiles(),
    store: store ?? MemoryMemberStore(),
  );
  await owner.login('synthetic', 'synthetic', loadMembers: loadMembers);
  return owner;
}

Matcher profileFailure(ProfileFailure value) =>
    isA<ProfileException>().having((error) => error.failure, 'failure', value);

void main() {
  test(
    'Capabilities is a closed contract, without changing session identity',
    () {
      expect(
        AppCapabilities.fromJson(capabilitiesJson()).chapterMembersAllowed,
        true,
      );
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (j) => j['extra'] = true,
        (j) => j.remove('grant_revision'),
        (j) => j['grant_revision'] = -1,
        (j) => j['grant_revision'] = 1.0,
        (j) => j['chapter_members_allowed'] = 1,
        (j) => j['account_id'] = '01001',
        (j) => j['generated_at'] = '2026-12-20T12:00:00Z',
        (j) => j['generated_at'] = '2026-02-30T12:00:00.000000Z',
      ]) {
        final json = capabilitiesJson();
        mutate(json);
        expect(() => AppCapabilities.fromJson(json), throwsFormatException);
      }
    },
  );

  test(
    'Foreign V1 projection validates exact fields and requested Chapter',
    () {
      final parsed = ChapterDirectorySnapshot.fromJson(
        directoryJson(),
        chapterId: foreignChapter,
      );
      expect(parsed.members.chapterId, foreignChapter);
      expect(parsed.members.members.single.updatedAt, isNull);
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (j) => j['extra'] = true,
        (j) => j['count'] = 2,
        (j) => j['grant_revision'] = -1,
        (j) => j['snapshot_id'] = 'unexpected',
        (j) => j['chapter']['id'] = '44628',
        (j) => j['chapter']['extra'] = true,
        (j) => j['members'][0]['extra'] = true,
        (j) => j['members'][0].remove('company'),
        (j) => j['members'][0]['id'] = 'synthetic',
        (j) => j['members'][0]['updated_at'] = '2026-12-20T12:00:00Z',
        (j) => j['members'][0]['full_name'] = null,
        (j) => j['members'][0]['latitude'] = 91,
        (j) {
          j['members'].add(Map<String, dynamic>.from(j['members'][0]));
          j['count'] = 2;
        },
      ]) {
        final json = directoryJson();
        mutate(json);
        expect(
          () => ChapterDirectorySnapshot.fromJson(
            json,
            chapterId: foreignChapter,
          ),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'Personal GET uses only Bearer, exact Chapter query and no redirects',
    () async {
      var calls = 0;
      final api = HttpChapterDirectoryApi(
        clientFactory: () => MockClient((r) async {
          calls++;
          expect(r.method, 'GET');
          expect(r.followRedirects, false);
          expect(r.headers['Authorization'], 'Bearer $testSessionToken');
          expect(r.headers['Cache-Control'], 'no-store');
          expect(r.bodyBytes, isEmpty);
          expect(
            r.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains(anyOf('cookie', 'x-api-key'))),
          );
          expect(r.url.host, 'it.roederstein.de');
          if (r.url.path == HttpChapterDirectoryApi.capabilitiesPath) {
            expect(r.url.query, isEmpty);
            return http.Response(
              jsonEncode(capabilitiesJson()),
              200,
              headers: {
                'content-type': 'application/json',
                'cache-control': 'private, no-store',
              },
            );
          }
          expect(r.url.path, HttpChapterDirectoryApi.membersPath);
          expect(r.url.queryParameters, {'chapter_id': foreignChapter});
          return http.Response(
            jsonEncode(directoryJson()),
            200,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'private, no-store',
            },
          );
        }),
      );
      expect((await api.capabilities(testSessionToken)).grantRevision, 1);
      expect(
        (await api.members(testSessionToken, foreignChapter)).accountId,
        '1001',
      );
      expect(calls, 2);
      await expectLater(
        api.members(testSessionToken, '01'),
        throwsA(profileFailure(ProfileFailure.invalidResponse)),
      );
      expect(calls, 2);
    },
  );

  test(
    'Transport rejects malformed/cacheable/oversized/redirect responses',
    () async {
      for (final (status, body, headers, expected) in [
        (401, 'malformed', <String, String>{}, ProfileFailure.expired),
        (403, '{}', <String, String>{}, ProfileFailure.forbidden),
        (429, '{}', {'retry-after': '90'}, ProfileFailure.rateLimited),
        (503, '{}', <String, String>{}, ProfileFailure.unavailable),
        (302, '{}', <String, String>{}, ProfileFailure.invalidResponse),
        (
          200,
          jsonEncode(capabilitiesJson()),
          {'content-type': 'application/json'},
          ProfileFailure.invalidResponse,
        ),
        (
          200,
          jsonEncode(capabilitiesJson()),
          {'content-type': 'text/html', 'cache-control': 'private, no-store'},
          ProfileFailure.invalidResponse,
        ),
        (
          200,
          '{"ok":true,"ok":true}',
          {
            'content-type': 'application/json',
            'cache-control': 'private, no-store',
          },
          ProfileFailure.invalidResponse,
        ),
        (
          200,
          ' ' * 16385,
          {
            'content-type': 'application/json',
            'cache-control': 'private, no-store',
          },
          ProfileFailure.invalidResponse,
        ),
      ]) {
        final api = HttpChapterDirectoryApi(
          clientFactory: () => MockClient(
            (_) async => http.Response(body, status, headers: headers),
          ),
        );
        await expectLater(
          api.capabilities(testSessionToken),
          throwsA(profileFailure(expected)),
        );
      }
      final huge = HttpChapterDirectoryApi(
        clientFactory: () => MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.value(List.filled(2 * 1024 * 1024 + 1, 32)),
            200,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'private, no-store',
            },
          ),
        ),
      );
      await expectLater(
        huge.members(testSessionToken, foreignChapter),
        throwsA(profileFailure(ProfileFailure.invalidResponse)),
      );
    },
  );

  test(
    'No grant leaves existing own roster, cache and session unchanged',
    () async {
      final store = MemoryMemberStore();
      final owner = await signedOwner(store: store, loadMembers: true);
      final own = owner.snapshot;
      final raw = store.value;
      final api = FixtureDirectory()..allowed = false;
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      expect(controller.canOpen, false);
      expect(controller.snapshot, isNull);
      expect(api.reads, isEmpty);
      expect(owner.snapshot, same(own));
      expect(store.value, raw);
      expect(owner.authenticated, true);
      controller.dispose();
      owner.dispose();
    },
  );

  test('Chapter-scoped RAM rechecks both access and roster without own store writes', () async {
    final store = MemoryMemberStore();
    final owner = await signedOwner(store: store, loadMembers: true);
    final raw = store.value;
    final own = owner.snapshot;
    final api = FixtureDirectory();
    final clock = FakeNearbyClock();
    final controller = ChapterDirectoryController(
      owner,
      api,
      clock: clock,
      automaticPolling: false,
    );
    await controller.refresh();
    await controller.openChapter(foreignChapter);
    expect(controller.snapshot?.members.chapterId, foreignChapter);
    await controller.openChapter('67890');
    expect(controller.snapshot?.members.chapterId, '67890');
    controller.closeChapter();
    final pending = Completer<AppCapabilities>();
    api.pendingCapabilities = () => pending.future;
    final reopen = controller.openChapter(foreignChapter);
    expect(controller.snapshot, isNull);
    pending.complete(AppCapabilities.fromJson(capabilitiesJson()));
    await reopen;
    expect(controller.snapshot?.members.chapterId, foreignChapter);
    expect(api.reads, [foreignChapter, '67890', foreignChapter]);
    expect(owner.snapshot, same(own));
    expect(store.value, raw);
    expect(api.checks, 4);
    controller.dispose();
    owner.dispose();
  });

  test(
    'Revision change discards every Chapter cache and fetches fresh data',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      await controller.openChapter('67890');
      api.revision = 2;
      await controller.openChapter(foreignChapter);
      expect(controller.snapshot?.grantRevision, 2);
      await controller.openChapter('67890');
      expect(api.reads, [foreignChapter, '67890', foreignChapter, '67890']);
      api.allowed = false;
      api.revision = 3;
      await controller.refresh();
      expect(controller.canOpen, false);
      expect(controller.snapshot, isNull);
      expect(owner.authenticated, true);
      controller.dispose();
      owner.dispose();
    },
  );

  test(
    'Resume and network failure hide private data; recovery refetches roster',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      controller.setForeground(false);
      expect(controller.snapshot, isNull);
      final pending = Completer<AppCapabilities>();
      api.pendingCapabilities = () => pending.future;
      controller.setForeground(true);
      expect(controller.snapshot, isNull);
      pending.completeError(const ProfileException(ProfileFailure.network));
      await controller.refresh();
      expect(controller.snapshot, isNull);
      expect(controller.error, ProfileFailure.network);
      api.pendingCapabilities = null;
      await controller.refresh();
      expect(controller.snapshot, isNotNull);
      expect(api.reads.length, 2);
      api.capabilityFailure = const ProfileException(ProfileFailure.network);
      await controller.refresh();
      expect(controller.snapshot, isNull);
      expect(controller.canOpen, false);
      controller.dispose();
      owner.dispose();
    },
  );

  test(
    'Monotonic expiry and invalid clocks prevent private data reuse',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final clock = FakeNearbyClock();
      final controller = ChapterDirectoryController(
        owner,
        api,
        clock: clock,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      clock.advance(const Duration(seconds: 60));
      expect(controller.canOpen, false);
      expect(controller.snapshot, isNull);
      clock.value = null;
      await controller.refresh();
      expect(controller.error, ProfileFailure.invalidResponse);
      expect(controller.snapshot, isNull);
      controller.dispose();
      owner.dispose();
    },
  );

  testWidgets(
    'A pending roster cannot extend the previous projection beyond 60 seconds',
    (tester) async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final clock = FakeNearbyClock();
      final controller = ChapterDirectoryController(
        owner,
        api,
        clock: clock,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      final previous = controller.snapshot;
      clock.advance(const Duration(seconds: 45));
      await tester.pump(const Duration(seconds: 45));
      final pending = Completer<ChapterDirectorySnapshot>();
      api.pendingMembers = (_) => pending.future;
      final refresh = controller.refresh();
      await tester.pump();
      expect(controller.snapshot, same(previous));
      var changed = false;
      controller.addListener(() => changed = true);
      clock.advance(const Duration(seconds: 15));
      await tester.pump(const Duration(seconds: 15));
      expect(
        changed,
        isTrue,
        reason: 'Expiry must remove the rendered private widgets without another poll.',
      );
      expect(controller.snapshot, isNull);
      expect(controller.canOpen, isFalse);
      pending.complete(
        ChapterDirectorySnapshot.fromJson(
          directoryJson(),
          chapterId: foreignChapter,
        ),
      );
      await refresh;
      expect(
        controller.snapshot,
        isNotNull,
        reason: 'Only the fresh complete response renews access.',
      );
    },
  );

  test(
    'A changed grant hides the previous roster before its replacement arrives',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      addTearDown(owner.dispose);
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      api.revision = 2;
      final pending = Completer<ChapterDirectorySnapshot>();
      api.pendingMembers = (_) => pending.future;
      final refresh = controller.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(controller.snapshot, isNull);
      pending.complete(
        ChapterDirectorySnapshot.fromJson(
          directoryJson(revision: 2),
          chapterId: foreignChapter,
        ),
      );
      await refresh;
      expect(controller.snapshot!.grantRevision, 2);
    },
  );

  test('Wrong account/Chapter/revision replies fail closed', () async {
    for (final json in [
      directoryJson(account: '1002'),
      directoryJson(chapter: '67890'),
      directoryJson(revision: 2),
    ]) {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      api.pendingMembers = (_) async => ChapterDirectorySnapshot.fromJson(
        json,
        chapterId: json['chapter']['id'],
      );
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      expect(controller.snapshot, isNull);
      expect(controller.error, ProfileFailure.invalidResponse);
      expect(owner.authenticated, true);
      controller.dispose();
      owner.dispose();
    }
    final owner = await signedOwner();
    final api = FixtureDirectory()..account = '1002';
    final controller = ChapterDirectoryController(
      owner,
      api,
      automaticPolling: false,
    );
    await controller.refresh();
    expect(controller.canOpen, false);
    expect(controller.error, ProfileFailure.invalidResponse);
    controller.dispose();
    owner.dispose();
  });

  test('Non-exported Chapter 403 keeps own session; 401 revokes it', () async {
    final owner = await signedOwner();
    final api = FixtureDirectory()
      ..memberFailure = const ProfileException(ProfileFailure.forbidden);
    final controller = ChapterDirectoryController(
      owner,
      api,
      automaticPolling: false,
    );
    await controller.refresh();
    await controller.openChapter(foreignChapter);
    expect(controller.error, ProfileFailure.forbidden);
    expect(controller.snapshot, isNull);
    expect(controller.canOpen, true);
    expect(owner.authenticated, true);
    api.memberFailure = null;
    api.capabilityFailure = const ProfileException(ProfileFailure.expired);
    await controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(owner.authenticated, false);
    expect(controller.snapshot, isNull);
    controller.dispose();
    owner.dispose();
  });

  test('Capability 403 removes previous access; Chapter 403 retains a fresh account grant', () async {
    final owner = await signedOwner();
    final api = FixtureDirectory()
      ..memberFailure = const ProfileException(ProfileFailure.forbidden);
    final controller = ChapterDirectoryController(
      owner,
      api,
      automaticPolling: false,
    );
    addTearDown(owner.dispose);
    addTearDown(controller.dispose);
    // Open immediately, before the constructor's capabilities request settles.
    await controller.openChapter(foreignChapter);
    expect(controller.snapshot, isNull);
    expect(controller.canOpen, isTrue);
    api.memberFailure = null;
    await controller.refresh();
    expect(controller.snapshot, isNotNull);
    api.capabilityFailure = const ProfileException(ProfileFailure.forbidden);
    await controller.refresh();
    expect(controller.snapshot, isNull);
    expect(controller.canOpen, isFalse);
    expect(owner.authenticated, isTrue);
  });

  test(
    '429 Retry-After blocks repeated manual reads until monotonic deadline',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory()
        ..capabilityFailure = const ProfileException(
          ProfileFailure.rateLimited,
          retryAfter: Duration(seconds: 90),
        );
      final clock = FakeNearbyClock();
      final controller = ChapterDirectoryController(
        owner,
        api,
        clock: clock,
        automaticPolling: false,
      );
      await controller.refresh();
      final initial = api.checks;
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      expect(api.checks, initial);
      clock.advance(const Duration(seconds: 89));
      await controller.refresh();
      expect(api.checks, initial);
      clock.advance(const Duration(seconds: 1));
      await controller.refresh();
      expect(api.checks, initial + 1);
      controller.dispose();
      owner.dispose();
    },
  );

  test('Late Chapter reply cannot overwrite a newer route', () async {
    final owner = await signedOwner();
    final api = FixtureDirectory();
    final pending = Completer<ChapterDirectorySnapshot>();
    api.pendingMembers = (chapter) => chapter == foreignChapter
        ? pending.future
        : Future.value(
            ChapterDirectorySnapshot.fromJson(
              directoryJson(chapter: chapter),
              chapterId: chapter,
            ),
          );
    final controller = ChapterDirectoryController(
      owner,
      api,
      automaticPolling: false,
    );
    await controller.refresh();
    final old = controller.openChapter(foreignChapter);
    await Future<void>.delayed(Duration.zero);
    await controller.openChapter('67890');
    pending.complete(
      ChapterDirectorySnapshot.fromJson(
        directoryJson(),
        chapterId: foreignChapter,
      ),
    );
    await old;
    expect(controller.snapshot?.members.chapterId, '67890');
    controller.dispose();
    owner.dispose();
  });

  test('Logout/account switch and late previous-account replies cannot restore foreign data', () async {
    final profiles = SwitchingProfiles();
    final owner = await signedOwner(profiles: profiles);
    final api = FixtureDirectory();
    final controller = ChapterDirectoryController(
      owner,
      api,
      automaticPolling: false,
    );
    await controller.refresh();
    await controller.openChapter(foreignChapter);
    final pending = Completer<AppCapabilities>();
    api.pendingCapabilities = () => pending.future;
    final old = controller.refresh();
    await owner.logout();
    expect(controller.snapshot, isNull);
    expect(controller.canOpen, false);
    profiles.account = '1002';
    api.account = '1002';
    api.pendingCapabilities = null;
    await owner.login('synthetic', 'synthetic', loadMembers: false);
    await controller.refresh();
    pending.complete(AppCapabilities.fromJson(capabilitiesJson()));
    await old;
    expect(controller.snapshot?.accountId, '1002');
    expect(controller.snapshot?.members.chapterId, foreignChapter);
    controller.dispose();
    owner.dispose();
  });

  test(
    'Photo from a revoked generation is never returned or written to own vault',
    () async {
      final store = MemoryMemberStore();
      final owner = await signedOwner(store: store);
      final api = FixtureDirectory()..photo = 'https://example.org/photo.jpg';
      final photo = PendingPhoto();
      final controller = ChapterDirectoryController(
        owner,
        api,
        photoLoader: photo,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      final task = controller.loadPhoto(
        controller.snapshot!.members.members.single,
      );
      api.allowed = false;
      api.revision = 2;
      await controller.refresh();
      photo.result.complete(Uint8List.fromList([1, 2, 3]));
      expect(await task, isNull);
      expect(store.photos, isEmpty);
      expect(controller.snapshot, isNull);
      controller.dispose();
      owner.dispose();
    },
  );
  test(
    'Active polling rechecks Chapter export and individual profile releases',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      expect(controller.snapshot!.members.members.length, 1);
      api.pendingMembers = (chapter) async {
        final json = directoryJson(chapter: chapter)..['members'] = <dynamic>[];
        json['count'] = 0;
        json['membership_complete'] = true;
        return ChapterDirectorySnapshot.fromJson(json, chapterId: chapter);
      };
      await controller.refresh();
      expect(controller.snapshot!.members.members, isEmpty);
      expect(api.reads, [foreignChapter, foreignChapter]);
      api.pendingMembers = null;
      api.memberFailure = const ProfileException(ProfileFailure.forbidden);
      await controller.refresh();
      expect(controller.snapshot, isNull);
      expect(controller.canOpen, true);
      expect(owner.authenticated, true);
      controller.dispose();
      owner.dispose();
    },
  );

  test(
    'A delayed roster cannot outlive its monotonic access validation',
    () async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final clock = FakeNearbyClock();
      final controller = ChapterDirectoryController(
        owner,
        api,
        clock: clock,
        automaticPolling: false,
      );
      await controller.refresh();
      final pending = Completer<ChapterDirectorySnapshot>();
      api.pendingMembers = (_) => pending.future;
      final opening = controller.openChapter(foreignChapter);
      await Future<void>.delayed(Duration.zero);
      clock.advance(const Duration(seconds: 60));
      pending.complete(
        ChapterDirectorySnapshot.fromJson(
          directoryJson(),
          chapterId: foreignChapter,
        ),
      );
      await opening;
      expect(controller.snapshot, isNull);
      expect(controller.canOpen, false);
      expect(controller.error, ProfileFailure.invalidResponse);
      controller.dispose();
      owner.dispose();
    },
  );

  testWidgets(
    'Foreground poll refreshes access and consented roster within 60 seconds',
    (tester) async {
      final owner = await signedOwner();
      final api = FixtureDirectory();
      final clock = FakeNearbyClock();
      final controller = ChapterDirectoryController(owner, api, clock: clock);
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      final checks = api.checks;
      final reads = api.reads.length;
      clock.advance(ChapterDirectoryController.accessPollInterval);
      await tester.pump(ChapterDirectoryController.accessPollInterval);
      await tester.pump();
      expect(api.checks, checks + 1);
      expect(api.reads.length, reads + 1);
      api.allowed = false;
      api.revision = 2;
      clock.advance(ChapterDirectoryController.accessPollInterval);
      await tester.pump(ChapterDirectoryController.accessPollInterval);
      await tester.pump();
      expect(controller.snapshot, isNull);
      expect(controller.canOpen, false);
      controller.dispose();
      owner.dispose();
    },
  );
  test(
    'Granted account without own Chapter roster can open foreign Chapters',
    () async {
      final profiles = FixtureProfiles()
        ..readFailure = ProfileFailure.forbidden;
      final owner = await signedOwner(profiles: profiles, loadMembers: true);
      expect(owner.authenticated, true);
      expect(owner.snapshot, isNull);
      final api = FixtureDirectory();
      final controller = ChapterDirectoryController(
        owner,
        api,
        automaticPolling: false,
      );
      await controller.refresh();
      await controller.openChapter(foreignChapter);
      expect(controller.snapshot!.members.chapterId, foreignChapter);
      expect(owner.snapshot, isNull);
      expect(owner.authenticated, true);
      controller.dispose();
      owner.dispose();
    },
  );
}
