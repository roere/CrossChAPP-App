import 'dart:async';
import 'dart:convert';

import '../local_connect/local_card.dart';
import '../nearby/nearby_clock.dart';
import '../members/member_profiles.dart';
import '../privacy/privacy_notice.dart';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import '../members/appbase_api.dart';
import '../members/members_controller.dart';
import '../nearby/nearby_controller.dart';

class SearchChoices {
  const SearchChoices({
    this.server = false,
    this.wifi = false,
    this.bluetooth = false,
    this.lan = false,
    this.aware = false,
    this.mesh = false,
    this.google = false,
    this.notifications = false,
    this.betaTest = false,
    this.betaConsentVersion = '',
    this.available = true,
    this.strategy = 'parallel',
  });
  final bool server,
      wifi,
      bluetooth,
      lan,
      aware,
      mesh,
      google,
      available,
      notifications,
      betaTest;
  final String strategy;
  final String betaConsentVersion;

  /// NAN and P2P can compete for the same radio. Existing conflicts keep Aware.
  SearchChoices withoutWifiConflict() =>
      wifi && aware ? copyWith(wifi: false) : this;
  bool get local => wifi || bluetooth || lan || aware || google;
  bool get any => available && (server || local);
  bool enabled(String channel) =>
      available &&
      switch (channel) {
        'server' => server,
        'wifi' => wifi,
        'bluetooth' => bluetooth,
        'lan' => lan,
        'aware' => aware,
        'google' => google,
        'mesh' => mesh && local,
        _ => false,
      };
  Map<String, Object> toMap() => {
    'server': server,
    'wifi': wifi,
    'bluetooth': bluetooth,
    'lan': lan,
    'aware': aware,
    'mesh': mesh,
    'google': google,
    'notifications': notifications,
    'betaTest': betaTest,
    'betaConsentVersion': betaConsentVersion,
    'available': available,
    'strategy': strategy,
  };
  factory SearchChoices.fromMap(Map<Object?, Object?> value) => SearchChoices(
    server: value['server'] == true,
    wifi: value['wifi'] == true,
    bluetooth: value['bluetooth'] == true,
    lan: value['lan'] == true,
    aware: value['aware'] == true,
    mesh: value['mesh'] == true,
    google: value['google'] == true,
    notifications: value['notifications'] == true,
    betaTest:
        value['betaTest'] == true &&
        value['betaConsentVersion'] == PrivacyNotice.policyId,
    betaConsentVersion: value['betaConsentVersion'] == PrivacyNotice.policyId
        ? PrivacyNotice.policyId
        : '',
    available: !value.containsKey('available') || value['available'] == true,
    strategy: value['strategy'] == 'automatic' ? 'automatic' : 'parallel',
  ).withoutWifiConflict();

  SearchChoices copyWith({
    bool? server,
    bool? wifi,
    bool? bluetooth,
    bool? lan,
    bool? aware,
    bool? mesh,
    bool? google,
    bool? notifications,
    bool? betaTest,
    String? betaConsentVersion,
    bool? available,
    String? strategy,
  }) => SearchChoices(
    server: server ?? this.server,
    wifi: wifi ?? this.wifi,
    bluetooth: bluetooth ?? this.bluetooth,
    lan: lan ?? this.lan,
    aware: aware ?? this.aware,
    mesh: mesh ?? this.mesh,
    google: google ?? this.google,
    notifications: notifications ?? this.notifications,
    betaTest: betaTest ?? this.betaTest,
    betaConsentVersion: betaConsentVersion ?? this.betaConsentVersion,
    available: available ?? this.available,
    strategy: strategy ?? this.strategy,
  );
}

abstract interface class MemberSearchService {
  Future<SearchChoices> load(String accountId);
  Future<void> save(String accountId, SearchChoices choices);
  Future<Map<Object?, Object?>> reconcile();
  Future<void> suspend();
  Future<void> radius(int value);
}

abstract interface class NearbyAlertService {
  Future<void> foundPeople(String accountId, List<String> people);
}

abstract interface class SearchPermissionService {
  /// False means the native window was not yet ready for a contextual request.
  Future<bool> requestPermissions(String accountId, {required bool automatic});
  Future<bool> openAppSettings();
}

class AndroidMemberSearch
    implements
        MemberSearchService,
        NearbyAlertService,
        SearchPermissionService {
  static const channel = MethodChannel('de.koenigsforst.bni_app/member_search');
  @override
  Future<SearchChoices> load(String accountId) async => SearchChoices.fromMap(
    await channel.invokeMapMethod<Object?, Object?>('load', {
          'accountId': accountId,
        }) ??
        const {},
  );
  @override
  Future<void> save(String accountId, SearchChoices choices) => channel
      .invokeMethod('save', {'accountId': accountId, ...choices.toMap()});
  @override
  Future<Map<Object?, Object?>> reconcile() async =>
      await channel.invokeMapMethod<Object?, Object?>('reconcile') ?? const {};
  @override
  Future<void> suspend() => channel.invokeMethod('suspend');
  @override
  Future<void> radius(int value) =>
      channel.invokeMethod('radius', {'value': value});
  @override
  Future<void> foundPeople(String accountId, List<String> people) => channel
      .invokeMethod('foundPeople', {'accountId': accountId, 'people': people});
  @override
  Future<bool> requestPermissions(
    String accountId, {
    required bool automatic,
  }) async {
    final state = await channel.invokeMapMethod<Object?, Object?>(
      'requestPermissions',
      {'accountId': accountId, 'automatic': automatic},
    );
    return state?['deferred'] != true;
  }

  @override
  Future<bool> openAppSettings() async =>
      await channel.invokeMethod<bool>('openAppSettings') ?? false;
}

/// Saved account choices are intent; interrupted radio/GPS state never edits them.
class MemberSearchController extends ChangeNotifier {
  MemberSearchController(this.service, this.members, this.nearby) {
    members.addListener(_accountChanged);
    nearby.addListener(_radiusChanged);
    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(resume()),
    );
    if (service is AndroidMemberSearch) {
      nearby.localProfileLoader = loadPeerProfile;
      nearby.diagnosticEvent = _betaEvent;
    }
    _accountChanged();
  }
  final MemberSearchService service;
  final MembersController members;
  final NearbyController nearby;
  Timer? _timer;
  String? accountId, _token;
  bool loaded = false, saving = false, failed = false;
  bool _disposed = false, _reconciling = false;
  bool requestingPermissions = false;
  int? _mapPermissionsGeneration;
  DateTime? _nextMapPermissionAttempt;
  int _generation = 0, _radius = 1000;
  int _profileReadGeneration = 0;
  String? _lastProfileStage, _lastProfileOutcome;
  Map<String, Object?> get profileReadDiagnostics => {
    'lastProfileStage': _lastProfileStage,
    'lastProfileOutcome': _lastProfileOutcome,
  };
  Set<String> _alertPeople = const {};
  String? _alertAccount;
  DateTime? _alertReportAt;
  SearchChoices choices = const SearchChoices();
  Map<Object?, Object?> runtime = const {};
  bool get authenticated => members.authenticated;
  Map<Object?, Object?> get _permissions =>
      runtime['permissions'] is Map ? runtime['permissions'] as Map : const {};
  bool get missingPermissions =>
      authenticated &&
      loaded &&
      _permissions['supported'] == true &&
      (_permissions['missing'] as List? ?? const []).isNotEmpty;
  bool get canRequestPermissions => _permissions['requestable'] == true;
  bool get permissionSettingsRequired =>
      _permissions['settingsRequired'] == true;
  List<Map<Object?, Object?>> get peers =>
      (runtime['peers'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<Object?, Object?>.from(e))
          .toList();
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _accountChanged() {
    if (_disposed || members.busy) return;
    final id = members.session?.accountId, token = members.session?.token;
    if (token == _token && id == accountId) {
      if ({
        ProfileFailure.forbidden,
        ProfileFailure.chapterSelection,
        ProfileFailure.resetRequired,
      }.contains(members.error)) {
        nearby.configureAutomatic(false, accountId: id);
        unawaited(service.suspend().catchError((Object _) {}));
      }
      return;
    }
    accountId = id;
    _token = token;
    _generation++;
    _profileReadGeneration++;
    _lastProfileStage = null;
    _lastProfileOutcome = null;
    loaded = false;
    failed = false;
    choices = const SearchChoices();
    runtime = const {};
    nearby.updateLocalPeers(const [], enabled: false);
    nearby.configureAutomatic(false, accountId: id);
    _notify();
    unawaited(_load(_generation, id));
  }

  Future<void> _load(int generation, String? id) async {
    try {
      final result = id == null
          ? const SearchChoices()
          : await service.load(id);
      if (_disposed || generation != _generation) return;
      choices = result.withoutWifiConflict();
      loaded = true;
      await service.radius(nearby.radius);
      await resume();
    } on MissingPluginException {
      if (!_disposed && generation == _generation) loaded = true;
    } catch (_) {
      if (!_disposed && generation == _generation) failed = true;
    }
    _notify();
  }

  Future<void> save(SearchChoices value) async {
    final id = accountId, token = _token, generation = _generation;
    if (id == null ||
        token == null ||
        saving ||
        requestingPermissions ||
        !authenticated) {
      return;
    }
    saving = true;
    _notify();
    try {
      final saved = value.withoutWifiConflict();
      await service.save(id, saved);
      if (_disposed || generation != _generation) return;
      choices = saved;
      loaded = true;
      failed = false;
      await resume();
    } finally {
      saving = false;
      _notify();
    }
  }

  /// Called only by the currently visible map. Polling/resume never prompts.
  Future<void> mapOpened() async {
    if (_mapPermissionsGeneration == _generation ||
        !choices.any ||
        (_nextMapPermissionAttempt?.isAfter(DateTime.now()) ?? false)) {
      return;
    }
    await _requestPermissions(automatic: true);
  }

  Future<void> requestPermissions() => _requestPermissions(automatic: false);

  Future<void> _requestPermissions({required bool automatic}) async {
    final permissions = service;
    final id = accountId, generation = _generation;
    if (_disposed ||
        permissions is! SearchPermissionService ||
        !loaded ||
        !authenticated ||
        id == null ||
        requestingPermissions ||
        saving) {
      return;
    }
    if ({
      ProfileFailure.forbidden,
      ProfileFailure.chapterSelection,
      ProfileFailure.resetRequired,
    }.contains(members.error)) {
      return;
    }
    requestingPermissions = true;
    if (automatic) _mapPermissionsGeneration = generation;
    _notify();
    try {
      final completed = await (permissions as SearchPermissionService)
          .requestPermissions(id, automatic: automatic);
      if (_disposed || generation != _generation) return;
      if (!completed && automatic) {
        _mapPermissionsGeneration = null;
        _nextMapPermissionAttempt = DateTime.now().add(
          const Duration(seconds: 2),
        );
      }
      if (completed) await resume();
    } on MissingPluginException {
      // iOS and older hosts do not implement Android search permissions.
    } finally {
      requestingPermissions = false;
      _notify();
    }
  }

  Future<bool> openPermissionSettings() async {
    final permissions = service;
    if (!authenticated || permissions is! SearchPermissionService) return false;
    return (permissions as SearchPermissionService).openAppSettings();
  }

  Future<void> resume() async {
    if (_disposed || _reconciling) return;
    _reconciling = true;
    final generation = _generation;
    try {
      final state = await service.reconcile();
      if (_disposed || generation != _generation) return;
      runtime = state;
      if (authenticated && state['authFailure'] == 'expired') {
        await members.rejectSession(ProfileFailure.expired);
        return;
      }
      if (authenticated &&
          state['authFailure'] == 'forbidden' &&
          members.error != ProfileFailure.forbidden) {
        await members.rejectSession(ProfileFailure.forbidden);
        return;
      }
      final blocked = {
        ProfileFailure.forbidden,
        ProfileFailure.chapterSelection,
        ProfileFailure.resetRequired,
      }.contains(members.error);
      nearby.deferAutomaticRequests(
        publishNanos: state['lastPublishNanos'] as int?,
        searchNanos: state['lastSearchNanos'] as int?,
      );
      nearby.configureAutomatic(
        loaded &&
            authenticated &&
            choices.available &&
            choices.server &&
            !blocked,
        accountId: accountId,
      );
      nearby.updateLocalPeers(
        peers,
        enabled:
            loaded &&
            authenticated &&
            choices.available &&
            choices.local &&
            !blocked,
      );
      failed = false;
      _notify();
    } on MissingPluginException {
      // Widget/non-Android hosts have no native services; no invented activation.
    } catch (_) {
      if (!_disposed && generation == _generation) {
        failed = true;
        _notify();
      }
    } finally {
      _reconciling = false;
    }
  }

  void _betaEvent(String stage, String? peerId) {
    if (!choices.betaTest ||
        !authenticated ||
        _disposed ||
        service is! AndroidMemberSearch) {
      return;
    }
    unawaited(
      AndroidMemberSearch.channel
          .invokeMethod<void>('betaEvent', {
            'accountId': accountId,
            'stage': stage,
            'peerId': ?peerId,
          })
          .catchError((Object _) {}),
    );
  }

  Future<MemberProfile> loadPeerProfile(String peerId) async {
    final request = ++_profileReadGeneration;
    void stage(String value) {
      if (request == _profileReadGeneration) {
        _lastProfileStage = value;
        _betaEvent(value, peerId);
      }
    }

    _lastProfileOutcome = 'loading';
    try {
      final profile = await _readPeerProfile(peerId, stage);
      if (request == _profileReadGeneration) _lastProfileOutcome = 'loaded';
      return profile;
    } catch (error) {
      if (request == _profileReadGeneration) {
        // Fixed categories only; exception messages may contain contact values.
        _lastProfileOutcome = switch (error) {
          PlatformException() => 'platform_error',
          FormatException() => 'invalid_data',
          StateError() => 'identity_unavailable',
          _ => 'unexpected_error',
        };
        _betaEvent(_lastProfileOutcome ?? 'unexpected_error', peerId);
      }
      rethrow;
    }
  }

  Future<MemberProfile> _readPeerProfile(
    String peerId,
    void Function(String) stage,
  ) async {
    stage('identity_before');
    final token = _token;
    if (!authenticated || token == null) throw StateError('peer_unavailable');
    String? raw;
    String? availability;
    Map<String, dynamic>? publicFields;
    try {
      stage('native_profile');
      final details = await AndroidMemberSearch.channel
          .invokeMapMethod<Object?, Object?>('profileDetails', {
            'peerId': peerId,
          });
      raw = details?['card'] as String?;
      stage('public_fields');
      final fields = details?['fields'];
      if (fields is String) {
        if (utf8.encode(fields).length > 49152) {
          throw const FormatException('profile_too_large');
        }
        final parsed = jsonDecode(fields);
        if (parsed is! Map<String, dynamic>) {
          throw const FormatException('invalid_public_profile');
        }
        publicFields = parsed;
      }
      final status = details?['availabilityStatus'];
      if (status is String &&
          RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(status)) {
        availability = status;
      }
    } on MissingPluginException {
      raw = await AndroidMemberSearch.channel.invokeMethod<String>('profile', {
        'peerId': peerId,
      });
    }
    stage('legacy_profile');
    raw ??= await AndroidMemberSearch.channel.invokeMethod<String>('profile', {
      'peerId': peerId,
    });
    stage('identity_after_profile');
    if (!authenticated ||
        token != _token ||
        !peers.any(
          (p) =>
              p['peerId'] == peerId &&
              p['status'] is Map &&
              (p['status'] as Map).values.contains('authenticated'),
        )) {
      throw StateError('peer_unavailable');
    }
    stage('contact_card');
    final card = LocalCard.decode(utf8.encode(raw!));
    String? photoUrl;
    Uint8List? photoBytes;
    try {
      stage('photo');
      final photo = await AndroidMemberSearch.channel
          .invokeMapMethod<Object?, Object?>('photo', {'peerId': peerId});
      photoUrl = safeProfilePhotoAddress(photo?['url']);
      final bytes = photo?['bytes'];
      if (bytes is Uint8List && bytes.isNotEmpty && bytes.length <= 8192) {
        photoBytes = bytes;
      }
    } on PlatformException {
      // Older native bridges and unavailable photos retain the contact card.
    } on MissingPluginException {
      // Existing contact-only clients remain usable.
    }
    stage('identity_after_photo');
    if (!authenticated ||
        token != _token ||
        !nearbyLocalIdentityAllowed(peerId)) {
      throw StateError('peer_unavailable');
    }
    stage('public_projection');
    return MemberProfile(
      id: 'local-$peerId',
      photoUrl: photoUrl ?? safeProfilePhotoAddress(publicFields?['photo_url']),
      photoBytes: photoBytes,
      availabilityStatus: availability,
      name: publicFields?['full_name'] as String? ?? card.name,
      company: publicFields?['company'] as String? ?? card.company,
      category: publicFields?['category'] as String?,
      description: publicFields?['business_description'] as String?,
      phone: publicFields?['phone'] as String? ?? card.phone,
      email: publicFields?['email'] as String? ?? card.email,
      website: publicFields == null
          ? card.website
          : safePublicProfileAddress(publicFields['website_url']),
      profileUrl: safePublicProfileAddress(publicFields?['profile_url']),
      street: publicFields?['street'] as String?,
      postalCode: publicFields?['postal_code'] as String?,
      city: publicFields?['city'] as String?,
      country: publicFields?['country_code'] as String?,
    );
  }

  bool nearbyLocalIdentityAllowed(String peerId) =>
      choices.available &&
      choices.local &&
      peers.any(
        (p) =>
            p['peerId'] == peerId &&
            p['channels'] is List &&
            p['status'] is Map &&
            (p['channels'] as List).any(
              (c) =>
                  c is String &&
                  choices.enabled(c) &&
                  (p['status'] as Map)[c] == 'authenticated',
            ),
      );

  Future<void> exportDiagnostics() async {
    final now = NearbyClock.system.nowNanos;
    await AndroidMemberSearch.channel.invokeMethod('diagnostics', {
      'markers': nearby.members.map((m) {
        final id = m.peerId ?? m.id;
        return <String, Object?>{
          'peer': id.substring(id.length > 8 ? id.length - 8 : 0),
          'channels': m.channels.toList(),
          'measurementAgeMs': DateTime.now()
              .difference(m.observedAt)
              .inMilliseconds,
          'expiresInMs': now == null ? null : (m.expiry.nanos - now) ~/ 1000000,
          'accuracy': m.accuracy,
        };
      }).toList(),
      'foreground': {
        'fresh': nearby.fresh,
        'error': nearby.error?.name,
        'profileError': nearby.profileError?.name,
        'profileBusy': nearby.profileBusy,
        'profileLoaded': nearby.selectedProfile != null,
        ...nearby.profileDiagnostics,
        ...profileReadDiagnostics,
        'count': nearby.members.length,
        'radius': nearby.radius,
      },
    });
  }

  void _radiusChanged() {
    if (_radius != nearby.radius) {
      _radius = nearby.radius;
      unawaited(service.radius(_radius).catchError((Object _) {}));
    }
    final alerts = service;
    final id = accountId;
    if (alerts is NearbyAlertService &&
        id != null &&
        loaded &&
        authenticated &&
        choices.notifications &&
        choices.enabled('server')) {
      final people = nearby.members
          .where((m) => !m.local)
          .map((m) => m.peerId ?? 'server:${m.id}')
          .toList();
      final now = DateTime.now();
      final elapsed = _alertReportAt == null
          ? null
          : now.difference(_alertReportAt!);
      if (_alertAccount != id ||
          !setEquals(_alertPeople, people.toSet()) ||
          elapsed == null ||
          elapsed.isNegative ||
          elapsed >= const Duration(seconds: 30)) {
        _alertAccount = id;
        _alertPeople = people.toSet();
        _alertReportAt = now;
        unawaited(
          (alerts as NearbyAlertService).foundPeople(id, people).catchError((
            Object _,
          ) {
            _alertReportAt = null;
          }),
        );
      }
    } else {
      _alertPeople = const {};
      _alertAccount = null;
      _alertReportAt = null;
    }
  }

  @override
  void dispose() {
    nearby.diagnosticEvent = null;
    _disposed = true;
    _generation++;
    _timer?.cancel();
    members.removeListener(_accountChanged);
    nearby.removeListener(_radiusChanged);
    // Closing a view must not stop saved background services.
    super.dispose();
  }
}
