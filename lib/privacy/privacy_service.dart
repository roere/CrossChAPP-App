import 'package:flutter/services.dart';

import '../members/appbase_api.dart';
import '../network/personal_json.dart';
import '../network/strict_json.dart';
import 'privacy_notice.dart';

abstract interface class PrivacyService {
  Future<bool> acknowledged(String accountId);
  Future<void> acknowledge(AppBaseSession session, PrivacyNotice notice);
  Future<void> betaDecision(
    AppBaseSession session,
    PrivacyNotice notice,
    bool enabled,
  );
}

class AppBasePrivacyService implements PrivacyService {
  AppBasePrivacyService({PersonalJson? wire}) : _wire = wire ?? PersonalJson();
  final PersonalJson _wire;
  static const path = '/api/plugins/crosschapp/app/v1/privacy-choice';
  static const _channel = MethodChannel(
    'de.koenigsforst.bni_app/member_search',
  );

  @override
  Future<bool> acknowledged(String accountId) async =>
      await _channel.invokeMethod<bool>('privacyAcknowledged', {
        'accountId': accountId,
        'policyId': PrivacyNotice.policyId,
      }) ??
      false;

  Future<Map<String, dynamic>> _record(
    AppBaseSession session,
    PrivacyNotice notice,
    String purpose,
    bool enabled,
  ) async {
    final reply = await _wire.request(
      'POST',
      path,
      token: session.token,
      body: notice.decision(purpose, enabled),
      maximumBytes: 4096,
    );
    if (reply.status != 200 || reply.json?['ok'] != true) {
      throw const ProfileException(ProfileFailure.unavailable);
    }
    final json = reply.json!;
    exactFields(json, {'ok', 'receipt'});
    final receipt = json['receipt'];
    if (receipt is! Map<String, dynamic>) {
      throw const FormatException('invalid_privacy_receipt');
    }
    exactFields(receipt, {
      'account_id',
      'policy_id',
      'language',
      'document_sha256',
      'purpose',
      'enabled',
      'confirmed_at',
    });
    if (receipt['account_id'] != session.accountId ||
        receipt['policy_id'] != PrivacyNotice.policyId ||
        receipt['language'] != notice.language ||
        receipt['document_sha256'] != notice.digest ||
        receipt['purpose'] != purpose ||
        receipt['enabled'] != enabled) {
      throw const FormatException('invalid_privacy_receipt');
    }
    strictUtc(receipt['confirmed_at']);
    return receipt;
  }

  @override
  Future<void> acknowledge(AppBaseSession session, PrivacyNotice notice) async {
    final receipt = await _record(session, notice, 'notice', true);
    await _channel.invokeMethod<void>('acknowledgePrivacy', {
      'accountId': session.accountId,
      'receipt': receipt,
    });
  }

  @override
  Future<void> betaDecision(
    AppBaseSession session,
    PrivacyNotice notice,
    bool enabled,
  ) async {
    await _record(session, notice, 'beta', enabled);
  }
}

class MemoryPrivacyService implements PrivacyService {
  final Map<String, PrivacyNotice> notices = {};
  final Map<String, bool> betaChoices = {};
  @override
  Future<bool> acknowledged(String accountId) async =>
      notices.containsKey(accountId);
  @override
  Future<void> acknowledge(AppBaseSession session, PrivacyNotice notice) async {
    notices[session.accountId] = notice;
  }

  @override
  Future<void> betaDecision(
    AppBaseSession session,
    PrivacyNotice notice,
    bool enabled,
  ) async {
    if (enabled && !await acknowledged(session.accountId)) {
      throw const ProfileException(ProfileFailure.forbidden);
    }
    betaChoices[session.accountId] = enabled;
  }
}
