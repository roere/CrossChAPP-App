import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';

import '../map/device_location.dart';
import '../members/member_profiles.dart';
import '../members/account_status_api.dart';
import '../members/member_sync.dart';
import '../network/personal_json.dart';
import '../network/strict_json.dart';
import 'nearby_clock.dart';

enum NearbyFailure {
  network,
  unavailable,
  expired,
  forbidden,
  conflict,
  position,
  inaccurate,
  rateLimited,
  invalidResponse,
  profileUnavailable,
  searchExpired,
  searchTooLarge,
  chapterSelection,
}

class NearbyException implements Exception {
  const NearbyException(this.failure, {this.retryAfter});
  final NearbyFailure failure;
  final Duration? retryAfter;
}

double nearbyDistance(double lat1, double lon1, double lat2, double lon2) {
  final phi1 = lat1 * math.pi / 180, phi2 = lat2 * math.pi / 180;
  final dlat = phi2 - phi1;
  final dlon =
      ((lon2 - lon1) * math.pi / 180 + math.pi) % (2 * math.pi) - math.pi;
  final a =
      (math.pow(math.sin(dlat / 2), 2) +
              math.cos(phi1) * math.cos(phi2) * math.pow(math.sin(dlon / 2), 2))
          .clamp(0.0, 1.0);
  return 2 * 6371008.8 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

bool nearbyInRadius(double distance, int radius) => distance <= radius + 0.001;

class NearbyMember {
  const NearbyMember({
    required this.id,
    required this.name,
    required this.chapterId,
    required this.chapterName,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.observedAt,
    required this.expiresAt,
    required this.expiry,
    this.peerId,
    this.memberId,
    this.local = false,
    this.channels = const {},
    this.availabilityStatus,
  });
  final String? peerId;
  final String? memberId;
  final bool local;
  final Set<String> channels;
  final String? availabilityStatus;
  final String id, name, chapterId, chapterName;
  final double latitude, longitude, accuracy;
  final DateTime observedAt, expiresAt;
  final NearbyDeadline expiry;
  double distanceFrom(DevicePosition point) =>
      nearbyDistance(point.latitude, point.longitude, latitude, longitude);
  String get revision =>
      '$latitude/$longitude/$accuracy/${observedAt.microsecondsSinceEpoch}/${expiresAt.microsecondsSinceEpoch}';
  NearbyMember withExpiry(NearbyDeadline value, {Set<String>? via}) =>
      NearbyMember(
        peerId: peerId,
        memberId: memberId,
        local: local,
        channels: via ?? channels,
        availabilityStatus: availabilityStatus,
        id: id,
        name: name,
        chapterId: chapterId,
        chapterName: chapterName,
        latitude: latitude,
        longitude: longitude,
        accuracy: accuracy,
        observedAt: observedAt,
        expiresAt: expiresAt,
        expiry: value,
      );
}

class NearbyPresence {
  const NearbyPresence({
    required this.control,
    required this.visible,
    required this.owned,
    required this.leaseId,
    required this.expiresAt,
    required this.expiry,
    required this.canSearch,
    required this.canPublish,
    this.blockReason,
  });
  final String control;
  final bool visible, owned, canSearch, canPublish;
  final String? leaseId, blockReason;
  final DateTime? expiresAt;
  final NearbyDeadline? expiry;
}

class NearbySearch {
  const NearbySearch(this.id, this.expiresAt, this.expiry, this.members);
  final String id;
  final DateTime expiresAt;
  final NearbyDeadline expiry;
  final List<NearbyMember> members;
}

class NearbyDetail {
  const NearbyDetail(this.profile, this.expiry);
  final MemberProfile profile;
  final NearbyDeadline expiry;
}

abstract interface class NearbyApi {
  Future<NearbyPresence> presence(String token);
  Future<NearbyPresence> publish(
    String token,
    DevicePosition position, {
    required String control,
    required String? leaseId,
    required bool activate,
  });
  Future<NearbyPresence> hide(String token, {required String control});
  Future<NearbySearch> search(
    String token,
    DevicePosition position,
    int radius,
  );
  Future<NearbyDetail> profile(
    String token,
    NearbyMember member, {
    required String searchId,
  });
}

class HttpNearbyApi implements NearbyApi {
  HttpNearbyApi({http.Client Function()? clientFactory, NearbyClock? clock})
    : _wire = PersonalJson(clientFactory: clientFactory),
      _clock = clock ?? NearbyClock.system;
  final PersonalJson _wire;
  final NearbyClock _clock;
  static const path = '/api/bni-app/v2/nearby/';
  Future<void> _mark(String operation) async {
    try {
      await const MethodChannel('de.koenigsforst.bni_app/member_search')
          .invokeMethod<void>(operation);
    } catch (_) {
      /* Other hosts have no persistent Android service. */
    }
  }

  Map<String, dynamic> _point(DevicePosition p) {
    if (!p.latitude.isFinite ||
        p.latitude.abs() > 90 ||
        !p.longitude.isFinite ||
        p.longitude.abs() > 180) {
      throw const NearbyException(NearbyFailure.position);
    }
    if (!p.accuracy.isFinite || p.accuracy <= 0 || p.accuracy > 100) {
      throw const NearbyException(NearbyFailure.inaccurate);
    }
    return {
      'latitude': p.latitude,
      'longitude': p.longitude,
      'accuracy_m': p.accuracy,
      'observed_at': wireUtc(p.timestamp),
    };
  }

  @override
  Future<NearbyPresence> presence(String token) => _presence(token, 'GET');
  @override
  Future<NearbyPresence> publish(
    String token,
    DevicePosition p, {
    required String control,
    required String? leaseId,
    required bool activate,
  }) => _presence(
    token,
    'PUT',
    control: control,
    body: {
      'operation': activate ? 'activate' : 'renew',
      'lease_id': activate ? null : opaqueId(leaseId),
      ..._point(p),
    },
  );
  @override
  Future<NearbyPresence> hide(String token, {required String control}) =>
      _presence(token, 'DELETE', control: control);

  Future<NearbyPresence> _presence(
    String token,
    String method, {
    String? control,
    Map<String, dynamic>? body,
  }) async {
    if (method == 'PUT') await _mark('markPublish');
    final time = NearbyRequestTime(_clock);
    final json = await _request(
      token,
      method,
      'presence',
      body: body,
      headers: control == null
          ? const {}
          : {'X-BNI-Nearby-Control': opaqueId(control)},
    );
    try {
      exactFields(json, {
        'ok',
        'schema_version',
        'generated_at',
        'visible',
        'owns_lease',
        'control_version',
        'lease_id',
        'expires_at',
        'capabilities',
      });
      final generated = _envelope(json);
      final capabilities = json['capabilities'];
      if (capabilities is! Map<String, dynamic>) {
        throw const FormatException('invalid_capabilities');
      }
      const limits = {
        'default_radius_m': 1000,
        'maximum_radius_m': 5000,
        'minimum_publish_interval_s': 30,
        'search_interval_s': 30,
        'presence_ttl_s': 120,
        'maximum_fix_age_s': 60,
        'maximum_future_skew_s': 10,
        'maximum_accuracy_m': 100,
        'maximum_members': 500,
        'maximum_search_response_bytes': 1048576,
        'search_context_ttl_s': 60,
        'maximum_request_body_bytes': 4096,
        'client_timeout_s': 10,
      };
      exactFields(capabilities, {
        'can_search',
        'can_publish',
        'publication_block_reason',
        'radius_values_m',
        ...limits.keys,
      });
      if (limits.entries.any(
            (e) =>
                capabilities[e.key] is! int || capabilities[e.key] != e.value,
          ) ||
          capabilities['can_search'] is! bool ||
          capabilities['can_publish'] is! bool ||
          capabilities['radius_values_m'] is! List ||
          (capabilities['radius_values_m'] as List).length != 3 ||
          [0, 1, 2].any(
            (i) =>
                capabilities['radius_values_m'][i] is! int ||
                capabilities['radius_values_m'][i] != [500, 1000, 5000][i],
          ) ||
          (capabilities['can_publish'] == true
              ? capabilities['publication_block_reason'] != null
              : !_nearbyErrors.contains(
                  capabilities['publication_block_reason'],
                )) ||
          json['visible'] is! bool ||
          json['owns_lease'] is! bool) {
        throw const FormatException('invalid_presence');
      }
      final owned = json['owns_lease'] as bool;
      if (owned != json['visible'] ||
          (!owned &&
              (json['lease_id'] != null || json['expires_at'] != null))) {
        throw const FormatException('inconsistent_presence');
      }
      final lease = owned ? opaqueId(json['lease_id']) : null;
      final expires = owned ? strictUtc(json['expires_at']) : null;
      final version = opaqueId(json['control_version']);
      time.validate();
      return NearbyPresence(
        control: version,
        visible: json['visible'],
        owned: owned,
        leaseId: lease,
        expiresAt: expires,
        expiry: expires == null ? null : time.deadline(generated, expires, 120),
        canSearch: capabilities['can_search'],
        canPublish: capabilities['can_publish'],
        blockReason: capabilities['publication_block_reason'],
      );
    } on FormatException {
      throw const NearbyException(NearbyFailure.invalidResponse);
    }
  }

  @override
  Future<NearbySearch> search(
    String token,
    DevicePosition p,
    int radius,
  ) async {
    if (![500, 1000, 5000].contains(radius)) {
      throw const NearbyException(NearbyFailure.position);
    }
    await _mark('markSearch');
    final time = NearbyRequestTime(_clock);
    final json = await _request(
      token,
      'POST',
      'search',
      headers: const {
        'X-BNI-Nearby-Peer-Ids': '1',
        'X-CrossChAPP-Encounters': '1',
        'X-CrossChAPP-Marker-Status': '1',
      },
      body: {..._point(p), 'radius_m': radius},
    );
    try {
      exactFields(json, {
        'ok',
        'schema_version',
        'generated_at',
        'radius_m',
        'search_id',
        'search_expires_at',
        'count',
        'members',
      });
      final generated = _envelope(json),
          expires = strictUtc(json['search_expires_at']);
      final searchId = opaqueId(json['search_id']);
      final rows = json['members'];
      if (json['radius_m'] is! int ||
          json['radius_m'] != radius ||
          rows is! List ||
          rows.length > 500 ||
          json['count'] is! int ||
          json['count'] != rows.length) {
        throw const FormatException('invalid_search');
      }
      final members = <NearbyMember>[];
      for (final row in rows) {
        if (row is! Map<String, dynamic>) {
          throw const FormatException('invalid_marker');
        }
        exactFields(row, {
          'id',
          'full_name',
          'chapter',
          'latitude',
          'longitude',
          'accuracy_m',
          'observed_at',
          'expires_at',
          if (row.containsKey('peer_id')) 'peer_id',
          if (row.containsKey('member_id')) 'member_id',
          if (row.containsKey('availability_status')) 'availability_status',
        });
        final availability = row['availability_status'];
        if (availability != null && !validAvailabilityStatus(availability)) {
          throw const FormatException('invalid_availability_status');
        }
        final memberId = row['member_id'];
        if (memberId != null && !validAccountId(memberId)) {
          throw const FormatException('invalid_member_id');
        }
        final peerId = row['peer_id'];
        if (peerId != null &&
            (peerId is! String ||
                !RegExp(r'^[a-f0-9]{64}$').hasMatch(peerId))) {
          throw const FormatException('invalid_peer_id');
        }
        final chapter = _chapter(row['chapter']);
        final lat = row['latitude'],
            lon = row['longitude'],
            accuracy = row['accuracy_m'];
        if (lat is! num ||
            lon is! num ||
            accuracy is! num ||
            !lat.isFinite ||
            !lon.isFinite ||
            !accuracy.isFinite ||
            lat.abs() > 90 ||
            lon.abs() > 180 ||
            accuracy <= 0 ||
            accuracy > 100) {
          throw const FormatException('invalid_marker_position');
        }
        final observed = strictUtc(row['observed_at']),
            expiry = strictUtc(row['expires_at']);
        if (!expiry.isAfter(observed) ||
            expiry.difference(observed) > const Duration(seconds: 120) ||
            observed.isAfter(generated.add(const Duration(seconds: 10)))) {
          throw const FormatException('invalid_marker_expiry');
        }
        members.add(
          NearbyMember(
            id: opaqueId(row['id']),
            peerId: peerId as String?,
            memberId: memberId as String?,
            channels: const {'server'},
            availabilityStatus: availability as String?,
            name: boundedText(row['full_name']),
            chapterId: chapter.$1,
            chapterName: chapter.$2,
            latitude: lat.toDouble(),
            longitude: lon.toDouble(),
            accuracy: accuracy.toDouble(),
            observedAt: observed,
            expiresAt: expiry,
            expiry: NearbyDeadline(time.epoch, 0),
          ),
        );
      }
      if (members.map((m) => m.id).toSet().length != members.length) {
        throw const FormatException('duplicate_marker');
      }
      // Keep the server filter authoritative at numerical radius boundaries.
      time.validate();
      return NearbySearch(
        searchId,
        expires,
        time.deadline(generated, expires, 60),
        List.unmodifiable(
          members.map(
            (m) => m.withExpiry(time.deadline(generated, m.expiresAt, 120)),
          ),
        ),
      );
    } on FormatException {
      throw const NearbyException(NearbyFailure.invalidResponse);
    }
  }

  @override
  Future<NearbyDetail> profile(
    String token,
    NearbyMember member, {
    required String searchId,
  }) async {
    final time = NearbyRequestTime(_clock);
    final json = await _request(
      token,
      'GET',
      'members/${opaqueId(member.id)}/profile',
      headers: {
        'X-BNI-Nearby-Search': opaqueId(searchId),
        'X-CrossChAPP-Profile-Status': '1',
        'X-CrossChAPP-Profile-Fields': '1',
      },
    );
    try {
      exactFields(json, {
        'ok',
        'schema_version',
        'generated_at',
        'nearby_id',
        'chapter',
        'valid_until',
        'member',
        if (json.containsKey('availability_status')) 'availability_status',
      });
      final generated = _envelope(json),
          expires = strictUtc(json['valid_until']);
      final chapter = _chapter(json['chapter']);
      final row = json['member'];
      if (json['nearby_id'] != member.id ||
          chapter.$1 != member.chapterId ||
          chapter.$2 != member.chapterName ||
          row is! Map<String, dynamic>) {
        throw const FormatException('invalid_detail');
      }
      exactFields(row, {
        ...profileFields,
        if (row.containsKey('email')) 'email',
      });
      boundedText(row['id']);
      boundedText(row['full_name']);
      if (row['updated_at'] != null) strictUtc(row['updated_at']);
      for (final key
          in {
            ...profileFields,
            if (row.containsKey('email')) 'email',
          }.difference({
            'latitude',
            'longitude',
            'id',
            'full_name',
            'updated_at',
          })) {
        if (row[key] != null) boundedText(row[key], limit: 32768, empty: true);
      }
      for (final (key, limit) in [('latitude', 90), ('longitude', 180)]) {
        final value = row[key];
        if (value != null &&
            (value is! num || !value.isFinite || value.abs() > limit)) {
          throw const FormatException('invalid_profile_coordinates');
        }
      }
      final safe = Map<String, dynamic>.from(row);
      final status = json['availability_status'];
      if (status != null && !validAvailabilityStatus(status)) {
        throw const FormatException('invalid_availability_status');
      }
      safe['availability_status'] = status;
      for (final key in [
        'website_url',
        'profile_url',
        'photo_url',
        'company_logo_url',
      ]) {
        safe[key] = safePublicProfileAddress(row[key]);
      }
      final profile = MemberProfile.fromJson(safe);
      time.validate();
      return NearbyDetail(profile, time.deadline(generated, expires, 60));
    } on FormatException {
      throw const NearbyException(NearbyFailure.invalidResponse);
    }
  }

  DateTime _envelope(Map<String, dynamic> json) {
    if (json['ok'] != true ||
        json['schema_version'] is! int ||
        json['schema_version'] != 2) {
      throw const FormatException('invalid_nearby_envelope');
    }
    return strictUtc(json['generated_at']);
  }

  (String, String) _chapter(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('invalid_chapter');
    }
    exactFields(value, {'id', 'name'});
    return (boundedText(value['id'], limit: 128), boundedText(value['name']));
  }

  Future<Map<String, dynamic>> _request(
    String token,
    String method,
    String operation, {
    Map<String, dynamic>? body,
    Map<String, String> headers = const {},
  }) async {
    try {
      final result = await _wire.request(
        method,
        path + operation,
        token: token,
        body: body,
        headers: headers,
      );
      if (result.status == 200 && result.json != null) return result.json!;
      final code = result.json?['error'];
      final failure = switch (result.status) {
        401 => NearbyFailure.expired,
        403 => NearbyFailure.forbidden,
        404 =>
          operation.startsWith('members/')
              ? NearbyFailure.profileUnavailable
              : NearbyFailure.unavailable,
        409 when code == 'nearby_search_expired' => NearbyFailure.searchExpired,
        409 when code == 'chapter_selection_required' =>
          NearbyFailure.chapterSelection,
        409 || 412 || 428 => NearbyFailure.conflict,
        422 when code == 'nearby_search_too_large' =>
          NearbyFailure.searchTooLarge,
        422 when code == 'nearby_position_inaccurate' =>
          NearbyFailure.inaccurate,
        422 => NearbyFailure.position,
        429 => NearbyFailure.rateLimited,
        503 => NearbyFailure.unavailable,
        _ => NearbyFailure.invalidResponse,
      };
      throw NearbyException(failure, retryAfter: result.retryAfter);
    } on JsonWireException catch (e) {
      throw NearbyException(
        e.failure == JsonWireFailure.network
            ? NearbyFailure.network
            : NearbyFailure.invalidResponse,
      );
    }
  }
}

const _nearbyErrors = {
  'nearby_invalid_json',
  'nearby_body_not_allowed',
  'unauthenticated',
  'nearby_forbidden',
  'nearby_personal_identity_required',
  'nearby_member_unavailable',
  'nearby_method_not_allowed',
  'nearby_lease_expired',
  'nearby_lease_conflict',
  'nearby_search_expired',
  'chapter_selection_required',
  'nearby_control_conflict',
  'nearby_request_too_large',
  'nearby_content_type_required',
  'nearby_invalid_parameters',
  'nearby_position_stale',
  'nearby_position_inaccurate',
  'nearby_search_too_large',
  'nearby_control_required',
  'nearby_rate_limited',
  'nearby_unavailable',
  'nearby_search_unavailable',
};
