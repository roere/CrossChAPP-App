import 'package:http/http.dart' as http;

import '../network/personal_json.dart';
import '../network/strict_json.dart';
import 'appbase_api.dart';
import 'member_profiles.dart';
import 'member_sync.dart' show profileFields, validAccountId;

/// Separate from the stable session and own-Chapter sync wire formats.
class AppCapabilities {
  const AppCapabilities({
    required this.accountId,
    required this.chapterMembersAllowed,
    required this.grantRevision,
  });
  final String accountId;
  final bool chapterMembersAllowed;
  final int grantRevision;

  factory AppCapabilities.fromJson(Map<String, dynamic> json) {
    exactFields(json, {
      'ok',
      'schema_version',
      'generated_at',
      'account_id',
      'chapter_members_allowed',
      'grant_revision',
    });
    if (json['ok'] != true ||
        (json['schema_version'] is! int || json['schema_version'] != 1) ||
        !validAccountId(json['account_id']) ||
        json['chapter_members_allowed'] is! bool ||
        json['grant_revision'] is! int ||
        (json['grant_revision'] as int) < 0) {
      throw const FormatException('invalid_app_capabilities');
    }
    strictUtc(json['generated_at']);
    return AppCapabilities(
      accountId: json['account_id'],
      chapterMembersAllowed: json['chapter_members_allowed'],
      grantRevision: json['grant_revision'],
    );
  }
}

class ChapterDirectorySnapshot {
  const ChapterDirectorySnapshot({
    required this.accountId,
    required this.grantRevision,
    required this.snapshotId,
    required this.members,
  });
  final String accountId;
  final int grantRevision;
  final String snapshotId;
  final MemberSnapshot members;

  factory ChapterDirectorySnapshot.fromJson(
    Map<String, dynamic> json, {
    required String chapterId,
  }) {
    exactFields(json, {
      'ok',
      'schema_version',
      'generated_at',
      'snapshot_id',
      'account_id',
      'grant_revision',
      'chapter',
      'membership_checked_at',
      'membership_complete',
      'source_state',
      'count',
      'members',
    });
    final chapter = json['chapter'];
    final rows = json['members'];
    if (json['ok'] != true ||
        (json['schema_version'] is! int || json['schema_version'] != 1) ||
        !validAccountId(json['account_id']) ||
        !validAccountId(chapterId) ||
        json['grant_revision'] is! int ||
        (json['grant_revision'] as int) < 0 ||
        json['snapshot_id'] is! String ||
        !RegExp(r'^snapshot-[a-f0-9]{64}$').hasMatch(json['snapshot_id']) ||
        chapter is! Map<String, dynamic> ||
        chapter['id'] != chapterId ||
        rows is! List ||
        rows.length > 10000) {
      throw const FormatException('invalid_chapter_directory');
    }
    exactFields(chapter, {'id', 'name'});
    boundedText(chapter['name']);
    strictUtc(json['generated_at']);
    if (json['membership_checked_at'] != null) {
      strictUtc(json['membership_checked_at'], output: false);
    }
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('invalid_chapter_member');
      }
      exactFields(row, {
        ...profileFields,
        if (row.containsKey('email')) 'email',
      });
      if (row['id'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['id']) ||
          row['updated_at'] != null) {
        throw const FormatException('invalid_chapter_member_identity');
      }
      for (final key in {
        ...profileFields,
        if (row.containsKey('email')) 'email',
      }.difference({'latitude', 'longitude', 'updated_at', 'id'})) {
        if (row[key] != null) boundedText(row[key], empty: true, limit: 32768);
      }
      boundedText(row['full_name']);
      for (final (key, limit) in [('latitude', 90), ('longitude', 180)]) {
        final value = row[key];
        if (value != null &&
            (value is! num ||
                !value.isFinite ||
                value < -limit ||
                value > limit)) {
          throw const FormatException('invalid_chapter_member_coordinates');
        }
      }
    }
    final value = MemberSnapshot.fromJson(json, chapterId: chapterId);
    return ChapterDirectorySnapshot(
      accountId: json['account_id'],
      grantRevision: json['grant_revision'],
      snapshotId: json['snapshot_id'],
      members: MemberSnapshot(
        chapterName: value.chapterName,
        chapterId: chapterId,
        accountId: json['account_id'],
        checkedAt: value.checkedAt,
        sourceState: value.sourceState,
        complete: value.complete,
        generatedAt: json['generated_at'],
        members: value.members,
      ),
    );
  }
}

abstract interface class ChapterDirectoryApi {
  Future<AppCapabilities> capabilities(String token);
  Future<ChapterDirectorySnapshot> members(String token, String chapterId);
}

class HttpChapterDirectoryApi implements ChapterDirectoryApi {
  HttpChapterDirectoryApi({http.Client Function()? clientFactory})
    : _wire = PersonalJson(clientFactory: clientFactory);
  final PersonalJson _wire;
  static const capabilitiesPath = '/api/bni-app/v1/capabilities';
  static const membersPath = '/api/bni-app/v1/chapter-members';

  Future<Map<String, dynamic>> _get(
    String token,
    String path, {
    Map<String, String>? query,
    int maximumBytes = 16384,
  }) async {
    try {
      final reply = await _wire.request(
        'GET',
        path,
        token: token,
        query: query,
        headers: const {'X-CrossChAPP-Profile-Fields': '1'},
        maximumBytes: maximumBytes,
      );
      if (reply.status != 200) {
        throw ProfileException(switch (reply.status) {
          401 => ProfileFailure.expired,
          403 => ProfileFailure.forbidden,
          404 || 503 => ProfileFailure.unavailable,
          429 => ProfileFailure.rateLimited,
          _ => ProfileFailure.invalidResponse,
        }, retryAfter: reply.retryAfter);
      }
      return reply.json ?? (throw const FormatException('missing_directory'));
    } on JsonWireException catch (error) {
      throw ProfileException(
        error.failure == JsonWireFailure.network
            ? ProfileFailure.network
            : ProfileFailure.invalidResponse,
      );
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
  }

  @override
  Future<AppCapabilities> capabilities(String token) async {
    final json = await _get(token, capabilitiesPath);
    try {
      return AppCapabilities.fromJson(json);
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
  }

  @override
  Future<ChapterDirectorySnapshot> members(
    String token,
    String chapterId,
  ) async {
    if (!validAccountId(chapterId)) {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
    final json = await _get(
      token,
      membersPath,
      query: {'chapter_id': chapterId},
      maximumBytes: 2 * 1024 * 1024,
    );
    try {
      return ChapterDirectorySnapshot.fromJson(json, chapterId: chapterId);
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
  }
}
