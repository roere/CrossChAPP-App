import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../network/personal_json.dart';
import '../network/strict_json.dart';
import '../nearby/nearby_clock.dart';
import 'member_profiles.dart';
import 'member_sync.dart';

enum ProfileFailure {
  credentials,
  disabled,
  unverified,
  expired,
  forbidden,
  unavailable,
  rateLimited,
  network,
  invalidResponse,
  logout,
  resetRequired,
  chapterSelection,
  storage,
  replacementExpired,
  replacementChanged,
}

class ProfileException implements Exception {
  const ProfileException(this.failure, {this.retryAfter});
  final ProfileFailure failure;
  final Duration? retryAfter;
}

class AppBaseSession {
  const AppBaseSession(this.token, this.name, {required this.accountId});
  final String token;
  final String name;
  final String accountId;
}

class AppLoginAttempt implements Exception {
  AppLoginAttempt(this.id, String nonce, this.deadline, this.clock)
    : _nonce = nonce;
  final String id;
  String? _nonce;
  final NearbyDeadline deadline;
  final NearbyClock clock;
  bool get valid => _nonce != null && deadline.valid(clock);
  void cancel() {
    _nonce = null;
  }
}

abstract interface class ProfileApi {
  Future<AppBaseSession> login(String identifier, String password);
  Future<AppBaseSession> confirmReplacement(AppLoginAttempt attempt);
  Future<MemberSnapshot> members(String token);
  Future<AppBaseSession> currentSession(String token);
  Future<MemberSyncResponse> sync(String token, {String? cursor});
  Future<void> logout(String token);
}

/// Personal AppBase sessions only. No machine-service credentials or redirects.
class AppBaseProfileApi implements ProfileApi {
  AppBaseProfileApi({http.Client Function()? clientFactory, NearbyClock? clock})
    : _clientFactory = clientFactory ?? http.Client.new,
      _sessionWire = PersonalJson(clientFactory: clientFactory),
      _clock = clock ?? NearbyClock.system;

  static const host = 'it.roederstein.de';
  static const chapterId = '44628';
  static const memberPath = '/api/bni-app/v1/member-profiles';
  static const syncPath = '/api/bni-app/v2/member-profiles/sync';
  final http.Client Function() _clientFactory;

  final PersonalJson _sessionWire;
  final NearbyClock _clock;
  static const sessionPath = '/api/bni-app/v1/session';

  @override
  Future<AppBaseSession> login(String identifier, String password) async {
    final start = _clock.nowNanos, epoch = _clock.epoch;
    if (start == null) throw const ProfileException(ProfileFailure.unavailable);
    final random = Random.secure();
    final nonce = base64UrlEncode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    try {
      final reply = await _sessionWire.request(
        'POST',
        '$sessionPath/login',
        body: {
          'identifier': identifier.trim(),
          'password': password,
          'client_nonce': nonce,
        },
        maximumBytes: 16384,
      );
      if (reply.status == 409 &&
          reply.json?['error'] == 'app_session_conflict') {
        final json = reply.json!;
        exactFields(json, {
          'ok',
          'error',
          'message',
          'replacement_required',
          'login_attempt_id',
          'expires_at',
        });
        if (json['ok'] != false || json['replacement_required'] != true) {
          throw const FormatException('invalid_replacement');
        }
        boundedText(json['message'], limit: 8192, empty: true);
        strictUtc(json['expires_at']);
        final attempt = AppLoginAttempt(
          opaqueId(json['login_attempt_id']),
          nonce,
          NearbyDeadline(epoch, start + 60000000000),
          _clock,
        );
        if (!attempt.valid) {
          throw const ProfileException(ProfileFailure.replacementExpired);
        }
        throw attempt;
      }
      return _issued(reply);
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

  @override
  Future<AppBaseSession> confirmReplacement(AppLoginAttempt attempt) async {
    if (!attempt.valid) {
      throw const ProfileException(ProfileFailure.replacementExpired);
    }
    final nonce = attempt._nonce;
    // Consumed locally before transport. Lost responses are never replayed.
    attempt.cancel();
    try {
      return _issued(
        await _sessionWire.request(
          'POST',
          '$sessionPath/confirm-replacement',
          body: {
            'login_attempt_id': attempt.id,
            'client_nonce': nonce,
            'confirm_replacement': true,
          },
          maximumBytes: 16384,
        ),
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

  AppBaseSession _issued(PersonalReply reply) {
    _sessionStatus(reply, login: true);
    final json = reply.json;
    if (json == null) throw const FormatException('missing_session_response');
    exactFields(json, {'ok', 'token', 'user'});
    final token = json['token'];
    if (json['ok'] != true ||
        token is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(token)) {
      throw const FormatException('invalid_session_token');
    }
    return _session(token, json['user']);
  }

  AppBaseSession _session(String token, Object? user) {
    if (user is! Map<String, dynamic>) {
      throw const FormatException('invalid_session_user');
    }
    exactFields(user, {
      'id',
      'firstName',
      'lastName',
      'active',
      'emailVerified',
    });
    if (!validAccountId(user['id']) ||
        user['active'] != true ||
        user['emailVerified'] != true) {
      throw const FormatException('invalid_session_user');
    }
    for (final key in ['firstName', 'lastName']) {
      if (user[key] != null) boundedText(user[key], empty: true);
    }
    return AppBaseSession(
      token,
      [
        user['firstName'],
        user['lastName'],
      ].whereType<String>().join(' ').trim(),
      accountId: user['id'],
    );
  }

  void _sessionStatus(PersonalReply reply, {bool login = false}) {
    if (reply.status == 200) return;
    throw ProfileException(switch (reply.status) {
      401 => login ? ProfileFailure.credentials : ProfileFailure.expired,
      403 => login ? ProfileFailure.disabled : ProfileFailure.forbidden,
      409 when reply.json?['error'] == 'app_session_conflict_changed' =>
        ProfileFailure.replacementChanged,
      409 when reply.json?['error'] == 'app_login_attempt_expired' =>
        ProfileFailure.replacementExpired,
      429 => ProfileFailure.rateLimited,
      404 || 503 => ProfileFailure.unavailable,
      _ => ProfileFailure.invalidResponse,
    }, retryAfter: reply.retryAfter);
  }

  @override
  Future<AppBaseSession> currentSession(String token) async {
    try {
      final reply = await _sessionWire.request(
        'GET',
        sessionPath,
        token: token,
        maximumBytes: 16384,
      );
      _sessionStatus(reply);
      final json = reply.json;
      if (json == null || json['ok'] != true) {
        throw const FormatException('invalid_session');
      }
      exactFields(json, {'ok', 'user'});
      return _session(token, json['user']);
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

  @override
  Future<MemberSyncResponse> sync(String token, {String? cursor}) async {
    final json = await _request(
      'GET',
      syncPath,
      token: token,
      query: cursor == null ? null : {'cursor': cursor},
    );
    try {
      return MemberSyncResponse.fromJson(json);
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
  }

  @override
  Future<MemberSnapshot> members(String token) async {
    final json = await _request(
      'GET',
      memberPath,
      token: token,
      query: {'chapter_id': chapterId},
    );
    try {
      return MemberSnapshot.fromJson(json, chapterId: chapterId);
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    }
  }

  @override
  Future<void> logout(String token) async {
    try {
      final reply = await _sessionWire.request(
        'DELETE',
        sessionPath,
        token: token,
        maximumBytes: 16384,
      );
      if (reply.status == 401) return;
      _sessionStatus(reply);
      final json = reply.json;
      if (json == null || json['ok'] != true) {
        throw const FormatException('invalid_logout');
      }
      exactFields(json, {'ok'});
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

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    String? token,
    Map<String, String>? query,
  }) async {
    final client = _clientFactory();
    try {
      return await (() async {
        final request = http.Request(method, Uri.https(host, path, query))
          ..followRedirects = false
          ..headers['Accept'] = 'application/json'
          ..headers['Cache-Control'] = 'no-store'
          ..headers['X-CrossChAPP-Profile-Fields'] = '1';
        if (token != null) request.headers['Authorization'] = 'Bearer $token';
        final response = await client.send(request);
        if (response.statusCode != 200) {
          if (response.statusCode == 409 && path == syncPath) {
            final buffer = BytesBuilder(copy: false);
            await for (final chunk in response.stream) {
              if (buffer.length + chunk.length > 4096) {
                throw const ProfileException(ProfileFailure.invalidResponse);
              }
              buffer.add(chunk);
            }
            final body = utf8.decode(buffer.takeBytes());
            final value = strictJsonObject(body);
            throw ProfileException(
              value['error'] == 'sync_reset_required'
                  ? ProfileFailure.resetRequired
                  : value['error'] == 'chapter_selection_required'
                  ? ProfileFailure.chapterSelection
                  : ProfileFailure.invalidResponse,
            );
          }
          if (response.statusCode == 401) {
            throw const ProfileException(ProfileFailure.expired);
          }
          if (response.statusCode == 403) {
            throw const ProfileException(ProfileFailure.forbidden);
          }
          if (response.statusCode == 404 || response.statusCode == 503) {
            throw const ProfileException(ProfileFailure.unavailable);
          }
          if (response.statusCode == 429) {
            final seconds =
                int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
            throw ProfileException(
              ProfileFailure.rateLimited,
              retryAfter: Duration(seconds: seconds.clamp(1, 86400)),
            );
          }
          throw const ProfileException(ProfileFailure.invalidResponse);
        }
        if (!(response.headers['content-type'] ?? '').toLowerCase().startsWith(
          'application/json',
        )) {
          throw const ProfileException(ProfileFailure.invalidResponse);
        }
        const maximum = 2 * 1024 * 1024;
        if ((response.contentLength ?? 0) > maximum) {
          throw const ProfileException(ProfileFailure.invalidResponse);
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > maximum) {
            throw const ProfileException(ProfileFailure.invalidResponse);
          }
          bytes.add(chunk);
        }
        final json = strictJsonObject(utf8.decode(bytes.takeBytes()));
        return json;
      })().timeout(const Duration(seconds: 15));
    } on ProfileException {
      rethrow;
    } on TimeoutException {
      throw const ProfileException(ProfileFailure.network);
    } on IOException {
      throw const ProfileException(ProfileFailure.network);
    } on http.ClientException {
      throw const ProfileException(ProfileFailure.network);
    } on FormatException {
      throw const ProfileException(ProfileFailure.invalidResponse);
    } finally {
      client.close();
    }
  }
}
