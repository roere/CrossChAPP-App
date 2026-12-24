import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/members/member_sync.dart';
import 'package:bni_app/map/chapter_meetings.dart';

const testSessionToken =
    '0000000000000000000000000000000000000000000000000000000000000000';

Map<String, dynamic> chapterJson() => {
  'ok': true,
  'schema_version': 1,
  'generated_at': '2026-12-13T12:00:00Z',
  'scope': 'local_active_chapters',
  'count': 0,
  'chapters': [],
};

const testChapters = ChapterMeetingSnapshot([
  ChapterMeeting(
    id: '12345',
    name: 'Beispielchapter',
    dataComplete: true,
    location: MeetingLocation(
      name: 'Beispielhotel',
      latitude: 51.16,
      longitude: 10.45,
    ),
  ),
]);

// Entirely synthetic, never obtained from the live service.
Map<String, dynamic> profileJson() => {
  'ok': true,
  'schema_version': 1,
  'generated_at': '2026-12-13T16:00:00Z',
  'snapshot_id': 'synthetic-snapshot',
  'chapter': {'id': '44628', 'name': 'Beispielchapter'},
  'membership_checked_at': '2026-12-04T16:36:35Z',
  'membership_complete': true,
  'source_state': 'stale',
  'count': 2,
  'members': [
    {
      'id': 'synthetic-kim',
      'full_name': 'Kim Muster',
      'company': 'Musterunternehmen',
      'city': 'Musterort',
      'postal_code': '01234',
      'street': 'Musterweg 1',
    },
    {
      'id': 'synthetic-alex',
      'full_name': 'Alex Beispiel',
      'company': 'Beispielfirma',
      'category': 'Gestaltung',
      'phone': '+49 000 000000',
      'business_description': 'Beratung & Gestaltung',
      'website_url': 'https://example.org/',
    },
  ],
};

const testCursor = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
const nextTestCursor = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
Map<String, dynamic> syncJson({String? cursor}) {
  final old = profileJson();
  final rows = (old['members'] as List)
      .map(
        (row) => <String, dynamic>{
          for (final key in profileFields) key: row[key],
          'updated_at': '2026-12-14T08:00:00.000001Z',
        },
      )
      .toList();
  return {
    'ok': true,
    'schema_version': 2,
    'generated_at': '2026-12-14T08:00:00.000000Z',
    'account_id': '1001',
    'chapter': old['chapter'],
    'mode': cursor == null ? 'full' : 'delta',
    'from_cursor': cursor,
    'next_cursor': testCursor,
    'membership_checked_at': old['membership_checked_at'],
    'membership_complete': old['membership_complete'],
    'source_state': old['source_state'],
    'count': rows.length,
    'upserts': cursor == null ? rows : <dynamic>[],
    'deleted_ids': <String>[],
  };
}

class FixtureProfiles implements ProfileApi {
  ProfileFailure? loginFailure;
  ProfileFailure? readFailure;
  ProfileFailure? logoutFailure;
  AppLoginAttempt? loginAttempt;
  int confirmations = 0;
  int logins = 0;
  int reads = 0;
  int logouts = 0;
  String? identifier;
  String? password;
  @override
  Future<AppBaseSession> login(String identifier, String password) async {
    logins++;
    this.identifier = identifier;
    this.password = password;
    if (loginFailure case final failure?) throw ProfileException(failure);
    if (loginAttempt case final attempt?) throw attempt;
    return const AppBaseSession(
      testSessionToken,
      'Testkonto',
      accountId: '1001',
    );
  }

  @override
  Future<AppBaseSession> confirmReplacement(AppLoginAttempt attempt) async {
    confirmations++;
    if (!attempt.valid) {
      throw const ProfileException(ProfileFailure.replacementExpired);
    }
    attempt.cancel();
    return const AppBaseSession(
      testSessionToken,
      'Testkonto',
      accountId: '1001',
    );
  }

  @override
  Future<MemberSnapshot> members(String token) async {
    reads++;
    if (readFailure case final failure?) throw ProfileException(failure);
    return MemberSnapshot.fromJson(profileJson(), chapterId: '44628');
  }

  @override
  Future<AppBaseSession> currentSession(String token) async =>
      AppBaseSession(token, 'Testkonto', accountId: '1001');
  final List<String?> cursors = [];
  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) async {
    reads++;
    cursors.add(cursor);
    if (readFailure case final failure?) throw ProfileException(failure);
    return MemberSyncResponse.fromJson(syncJson(cursor: cursor));
  }

  @override
  Future<void> logout(String token) async {
    logouts++;
    if (logoutFailure case final failure?) throw ProfileException(failure);
  }
}
