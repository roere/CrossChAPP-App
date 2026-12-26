import 'dart:convert';

import '../members/appbase_api.dart';
import '../members/member_profiles.dart';
import '../members/private_profile.dart';
import '../members/member_sync.dart' show profileFields;
import '../network/personal_json.dart';
import '../network/strict_json.dart';
import 'local_card.dart';

class SelfProfile {
  const SelfProfile(
    this.accountId,
    this.memberId,
    this.card, {
    this.chapterId,
    this.publicProfile,
    this.privateProfile,
  });
  final MemberProfile? publicProfile;
  final PrivateProfile? privateProfile;
  final String accountId, memberId;
  final LocalCard card;
  final String? chapterId;
  Map<String, dynamic> toStored() => {
    'version': 1,
    'account_id': accountId,
    'member_id': memberId,
    'chapter_id': chapterId,
    'card': card.encode(),
    if (publicProfile != null) 'public_profile': publicProfile!.toJson(),
    if (privateProfile != null) 'private_profile': privateProfile!.toJson(),
  };
  factory SelfProfile.fromStored(Map<String, dynamic> value, String accountId) {
    exactFields(value, {
      'version',
      'account_id',
      'member_id',
      'chapter_id',
      'card',
      if (value.containsKey('public_profile')) 'public_profile',
      if (value.containsKey('private_profile')) 'private_profile',
    });
    if (value['version'] != 1 ||
        value['account_id'] != accountId ||
        value['card'] is! String) {
      throw const FormatException('invalid_stored_self_profile');
    }
    final id = boundedText(value['member_id'], limit: 128);
    final chapter = value['chapter_id'];
    if (chapter != null) boundedText(chapter, limit: 128);
    return SelfProfile(
      accountId,
      id,
      LocalCard.decode(utf8.encode(value['card'] as String)),
      chapterId: chapter as String?,
      publicProfile: _public(value['public_profile'], id),
      privateProfile: _private(value['private_profile']),
    );
  }
}

abstract interface class SelfProfileApi {
  Future<SelfProfile> read(AppBaseSession session);
}

/// Owner-bound private fields are separate from the released public projection.
/// Never guess an owner by name, eMail or selection from another person's profile.
class AppBaseSelfProfile implements SelfProfileApi {
  AppBaseSelfProfile({PersonalJson? wire}) : _wire = wire ?? PersonalJson();
  final PersonalJson _wire;
  static const path = '/api/bni-app/v1/self-profile';
  @override
  Future<SelfProfile> read(AppBaseSession session) async {
    try {
      final result = await _wire.request(
        'GET',
        path,
        token: session.token,
        maximumBytes: 524288,
        headers: const {'X-CrossChAPP-Own-Profile': '1'},
      );
      if (result.status != 200) {
        throw ProfileException(switch (result.status) {
          401 => ProfileFailure.expired,
          403 => ProfileFailure.forbidden,
          404 || 503 => ProfileFailure.unavailable,
          409 => ProfileFailure.chapterSelection,
          429 => ProfileFailure.rateLimited,
          _ => ProfileFailure.invalidResponse,
        });
      }
      final json = result.json!;
      exactFields(json, {
        'ok',
        'schema_version',
        'generated_at',
        'account_id',
        'chapter',
        'profile',
        if (json.containsKey('public_profile')) 'public_profile',
        if (json.containsKey('private_profile')) 'private_profile',
      });
      if (json['ok'] != true ||
          json['schema_version'] is! int ||
          json['schema_version'] != 1 ||
          json['account_id'] != session.accountId) {
        throw const FormatException('wrong_owner');
      }
      strictUtc(json['generated_at']);
      final chapter = json['chapter'], profile = json['profile'];
      if (chapter is! Map<String, dynamic> ||
          profile is! Map<String, dynamic>) {
        throw const FormatException('invalid_profile');
      }
      exactFields(chapter, {'id', 'name'});
      exactFields(profile, {
        'id',
        'full_name',
        'company',
        'phone',
        'email',
        'website_url',
      });
      boundedText(chapter['id'], limit: 128);
      final id = boundedText(profile['id'], limit: 128);
      final url = profile['website_url'];
      if (url != null && safePublicProfileAddress(url) != url) {
        throw const FormatException('unsafe_profile_url');
      }
      final card = LocalCard.decode(
        utf8.encode(
          jsonEncode({
            'schema_version': 1,
            'name': profile['full_name'],
            'chapter': chapter['name'],
            'company': profile['company'],
            'phone': profile['phone'],
            'email': profile['email'],
            'website': url,
          }),
        ),
      );
      return SelfProfile(
        session.accountId,
        id,
        card,
        chapterId: chapter['id'] as String,
        publicProfile: _public(json['public_profile'], id),
        privateProfile: _private(json['private_profile']),
      );
    } on JsonWireException catch (e) {
      throw ProfileException(
        e.failure == JsonWireFailure.network
            ? ProfileFailure.network
            : ProfileFailure.invalidResponse,
      );
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
  }
}

MemberProfile? _public(Object? value, String id) {
  if (value == null) return null;
  if (value is! Map<String, dynamic>) {
    throw const FormatException('invalid_public_profile');
  }
  exactFields(value, {
    ...profileFields,
    if (value.containsKey('email')) 'email',
  });
  if (value['id'] != id) throw const FormatException('wrong_public_owner');
  return MemberProfile.fromJson(value);
}

PrivateProfile? _private(Object? value) {
  if (value == null) return null;
  if (value is! Map<String, dynamic>) {
    throw const FormatException('invalid_private_profile');
  }
  return PrivateProfile.fromJson(value);
}
