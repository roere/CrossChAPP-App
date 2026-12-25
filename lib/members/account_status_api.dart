import '../network/personal_json.dart';
import '../network/strict_json.dart';
import 'appbase_api.dart';

bool validAvailabilityStatus(Object? value) =>
    value is String && RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(value);

abstract interface class AccountStatusApi {
  Future<String?> read(AppBaseSession session);
  Future<void> save(AppBaseSession session, String value);
  Future<String?> profile(AppBaseSession session, String memberId);
}

class HttpAccountStatusApi implements AccountStatusApi {
  HttpAccountStatusApi({PersonalJson? wire}) : _wire = wire ?? PersonalJson();
  final PersonalJson _wire;
  static const path = '/api/plugins/bni-connector/app/v1/account-status';

  Future<String?> _request(
    AppBaseSession session,
    String method,
    String url, {
    String? value,
    String? memberId,
  }) async {
    final reply = await _wire.request(
      method,
      url,
      token: session.token,
      body: value == null ? null : {'status_id': value},
      maximumBytes: 16384,
    );
    final json = reply.json;
    if (reply.status != 200 || json == null) {
      throw const FormatException('status_unavailable');
    }
    exactFields(json, {
      'ok',
      'schema_version',
      'generated_at',
      'account_id',
      'status_id',
      if (memberId != null) 'member_id',
    });
    if (json['ok'] != true ||
        json['schema_version'] != 1 ||
        json['account_id'] != session.accountId ||
        (memberId != null && json['member_id'] != memberId) ||
        (json['status_id'] != null &&
            !validAvailabilityStatus(json['status_id']))) {
      throw const FormatException('invalid_status');
    }
    strictUtc(json['generated_at']);
    return json['status_id'] as String?;
  }

  @override
  Future<String?> read(AppBaseSession session) =>
      _request(session, 'GET', path);
  @override
  Future<void> save(AppBaseSession session, String value) async {
    if (!validAvailabilityStatus(value)) throw ArgumentError.value(value);
    if (await _request(session, 'PUT', path, value: value) != value) {
      throw const FormatException('status_not_saved');
    }
  }

  @override
  Future<String?> profile(AppBaseSession session, String memberId) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(memberId)) {
      return Future.value();
    }
    return _request(
      session,
      'GET',
      '$path/profiles/$memberId',
      memberId: memberId,
    );
  }
}
