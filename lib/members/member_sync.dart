import 'member_profiles.dart';

const profileFields = {
  'id',
  'updated_at',
  'full_name',
  'first_name',
  'last_name',
  'company',
  'category',
  'business_description',
  'phone',
  'website_url',
  'profile_url',
  'photo_url',
  'company_logo_url',
  'street',
  'postal_code',
  'city',
  'country_code',
  'latitude',
  'longitude',
};

bool validAccountId(Object? value) =>
    value is String && RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(value);
bool validCursor(Object? value) =>
    value is String && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value);
bool utcTime(Object? value, {bool microseconds = false}) =>
    value is String &&
    RegExp(
      microseconds
          ? r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$'
          : r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$',
    ).hasMatch(value) &&
    DateTime.tryParse(value) != null;

class MemberSyncResponse {
  MemberSyncResponse._(this.json, this.upserts, this.deletedIds);
  final Map<String, dynamic> json;
  final List<MemberProfile> upserts;
  final List<String> deletedIds;
  String get accountId => json['account_id'] as String;
  String get chapterId => (json['chapter'] as Map)['id'] as String;
  String? get fromCursor => json['from_cursor'] as String?;
  String get nextCursor => json['next_cursor'] as String;
  bool get full => json['mode'] == 'full';

  factory MemberSyncResponse.fromJson(Map<String, dynamic> json) {
    const rootFields = {
      'ok',
      'schema_version',
      'generated_at',
      'account_id',
      'chapter',
      'mode',
      'from_cursor',
      'next_cursor',
      'membership_checked_at',
      'membership_complete',
      'source_state',
      'count',
      'upserts',
      'deleted_ids',
    };
    final chapter = json['chapter'];
    final rows = json['upserts'];
    final deleted = json['deleted_ids'];
    final full = json['mode'] == 'full';
    if (json.keys.toSet().difference(rootFields).isNotEmpty ||
        !json.keys.toSet().containsAll(rootFields) ||
        json['ok'] != true ||
        json['schema_version'] != 2 ||
        !validAccountId(json['account_id']) ||
        !utcTime(json['generated_at']) ||
        chapter is! Map<String, dynamic> ||
        !validAccountId(chapter['id']) ||
        chapter['name'] is! String ||
        (chapter['name'] as String).trim().isEmpty ||
        !{'full', 'delta'}.contains(json['mode']) ||
        !validCursor(json['next_cursor']) ||
        (full
            ? json['from_cursor'] != null
            : !validCursor(json['from_cursor'])) ||
        json['membership_complete'] is! bool ||
        !{'ready', 'stale', 'partial'}.contains(json['source_state']) ||
        (json['source_state'] == 'ready' &&
            json['membership_complete'] != true) ||
        (json['membership_checked_at'] != null &&
            !utcTime(json['membership_checked_at'])) ||
        json['count'] is! int ||
        (json['count'] as int) < 0 ||
        (json['count'] as int) > 10000 ||
        rows is! List ||
        deleted is! List ||
        rows.length > 10000 ||
        deleted.length > 10000 ||
        (full && (deleted.isNotEmpty || rows.length != json['count']))) {
      throw const FormatException('invalid_member_sync');
    }
    final members = <MemberProfile>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic> ||
          row.keys.toSet().difference({...profileFields, 'email'}).isNotEmpty ||
          !row.keys.toSet().containsAll(profileFields) ||
          !utcTime(row['updated_at'], microseconds: true)) {
        throw const FormatException('invalid_sync_profile');
      }
      for (final key in {
        ...profileFields,
        if (row.containsKey('email')) 'email',
      }.difference({'latitude', 'longitude'})) {
        final value = row[key];
        if (value != null && (value is! String || value.length > 32768)) {
          throw const FormatException('invalid_profile_text');
        }
      }
      for (final (key, limit) in [('latitude', 90), ('longitude', 180)]) {
        final value = row[key];
        if (value != null &&
            (value is! num || !value.isFinite || value.abs() > limit)) {
          throw const FormatException('invalid_coordinates');
        }
      }
      members.add(MemberProfile.fromJson(row));
    }
    if (deleted.any((id) => id is! String || id.isEmpty || id.length > 32768) ||
        deleted.toSet().length != deleted.length ||
        members.map((m) => m.id).toSet().length != members.length ||
        members.any((m) => deleted.contains(m.id))) {
      throw const FormatException('inconsistent_sync');
    }
    return MemberSyncResponse._(
      Map.unmodifiable(json),
      List.unmodifiable(members),
      List<String>.unmodifiable(deleted),
    );
  }

  MemberSnapshot apply(
    MemberSnapshot? previous, {
    required String accountId,
    required String? requestedCursor,
  }) {
    if (this.accountId != accountId ||
        (full && requestedCursor != null) ||
        (!full &&
            (previous == null ||
                previous.accountId != accountId ||
                previous.chapterId != chapterId ||
                previous.cursor != fromCursor ||
                requestedCursor != fromCursor))) {
      throw const FormatException('sync_scope_or_cursor_mismatch');
    }
    final members = {
      if (!full)
        for (final member in previous!.members) member.id: member,
    };
    for (final id in deletedIds) {
      members.remove(id);
    }
    for (final member in upserts) {
      members[member.id] = member;
    }
    if (members.length != json['count']) {
      throw const FormatException('sync_count_mismatch');
    }
    final ordered = members.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return MemberSnapshot(
      accountId: accountId,
      chapterId: chapterId,
      cursor: nextCursor,
      generatedAt: json['generated_at'] as String,
      chapterName: (json['chapter'] as Map)['name'] as String,
      checkedAt: json['membership_checked_at'] == null
          ? null
          : DateTime.parse(json['membership_checked_at'] as String),
      sourceState: json['source_state'] as String,
      complete: json['membership_complete'] as bool,
      members: List.unmodifiable(ordered),
    );
  }
}

Map<String, dynamic> storedSnapshot(MemberSnapshot snapshot) => {
  'ok': true,
  'schema_version': 2,
  'generated_at': snapshot.generatedAt,
  'account_id': snapshot.accountId,
  'chapter': {'id': snapshot.chapterId, 'name': snapshot.chapterName},
  'mode': 'full',
  'from_cursor': null,
  'next_cursor': snapshot.cursor,
  'membership_checked_at': snapshot.checkedAt?.toUtc().toIso8601String(),
  'membership_complete': snapshot.complete,
  'source_state': snapshot.sourceState,
  'count': snapshot.members.length,
  'upserts': snapshot.members.map((m) => m.toJson()).toList(),
  'deleted_ids': <String>[],
};
