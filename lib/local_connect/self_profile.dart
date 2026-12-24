import 'dart:convert';

import '../members/appbase_api.dart';
import '../members/member_profiles.dart';
import '../network/personal_json.dart';
import '../network/strict_json.dart';
import 'local_card.dart';

class SelfProfile {
  const SelfProfile(this.accountId, this.memberId, this.card, {this.chapterId});
  final String accountId, memberId;
  final LocalCard card;
  final String? chapterId;
  Map<String, dynamic> toStored() => {
    'version': 1,
    'account_id': accountId,
    'member_id': memberId,
    'chapter_id': chapterId,
    'card': card.encode(),
  };
  factory SelfProfile.fromStored(Map<String, dynamic> value, String accountId) {
    exactFields(value, {
      'version',
      'account_id',
      'member_id',
      'chapter_id',
      'card',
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
    );
  }
}

abstract interface class SelfProfileApi {
  Future<SelfProfile> read(AppBaseSession session);
}

/// Proposed dedicated read projection for the existing canonical account/member
/// binding. The companion AppBase chat must implement/approve this addition.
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
        maximumBytes: 16384,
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
