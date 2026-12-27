import 'dart:async';

import 'package:flutter/foundation.dart';

import '../map/device_location.dart';
import '../members/appbase_api.dart';
import '../members/account_status_api.dart';
import '../members/member_profiles.dart';
import '../members/members_controller.dart';
import 'nearby_api.dart';
import 'nearby_clock.dart';

class NearbyController extends ChangeNotifier {
  NearbyController(
    this._api,
    this._members, {
    DateTime Function()? clock,
    NearbyClock? monotonicClock,
    bool startTimer = true,
    bool enabled = true,
  }) : _wall = clock ?? DateTime.now,
       _clock = monotonicClock ?? NearbyClock.system,
       _searchEnabled = enabled,
       _timersEnabled = startTimer {
    _token = _members.session?.token;
    _members.addListener(_sessionChanged);
    if (startTimer) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
  }
  final NearbyApi _api;
  final MembersController _members;
  final DateTime Function() _wall;
  final NearbyClock _clock;
  final bool _timersEnabled;
  Timer? _timer;
  bool _disposed = false, _foreground = true;
  bool _searchEnabled, _automatic = false, _autoDesired = false;
  String? _autoAccount;
  bool get _handoff =>
      _automatic &&
      _autoDesired &&
      !_foreground &&
      _token == _members.session?.token &&
      _autoAccount == _members.session?.accountId;

  void configureAutomatic(bool enabled, {required String? accountId}) {
    final changed =
        !_automatic || _autoDesired != enabled || _autoAccount != accountId;
    _automatic = true;
    _autoDesired = enabled;
    _autoAccount = accountId;
    _searchEnabled = enabled;
    if (changed) {
      _generation++;
      _stopSharing();
      _clearResults(reason: 'configuration');
      _notify();
    }
    _ensureAutomatic();
  }

  void deferAutomaticRequests({int? publishNanos, int? searchNanos}) {
    if (publishNanos != null && publishNanos > (_lastPublish ?? 0)) {
      _lastPublish = publishNanos;
    }
    if (searchNanos != null && searchNanos > (_lastSearch ?? 0)) {
      _lastSearch = searchNanos;
    }
  }

  void _ensureAutomatic() {
    final now = _clock.nowNanos;
    if (!_automatic ||
        !_autoDesired ||
        !_foreground ||
        !fresh ||
        !authenticated ||
        _autoAccount != _members.session?.accountId ||
        requestedVisible ||
        _blocked('publish') ||
        now == null ||
        _lastPublish != null && now - _lastPublish! < 30000000000) {
      return;
    }
    requestedVisible = true;
    _activationPending = true;
    unawaited(refresh(force: true));
  }

  int _generation = 0, _selectionGeneration = 0;
  String? _token;
  Future<void> _mutations = Future.value();
  Future<void>? _refreshing;
  bool _refreshAgain = false, _activationPending = false;
  bool requestedVisible = false, busy = false;
  bool get authenticated => _token != null;
  DevicePosition? position;
  int? _fixReceived, _fixInitialAge;
  Object? _fixEpoch;
  int radius = 1000;
  List<NearbyMember> _rows = const [];
  List<NearbyMember> _localRows = const [];
  Future<MemberProfile> Function(String peerId)? localProfileLoader;
  void Function(String stage, String? peerId)? diagnosticEvent;
  void updateLocalPeers(
    List<Map<Object?, Object?>> peers, {
    required bool enabled,
  }) {
    final now = _clock.nowNanos;
    final rows = <NearbyMember>[];
    if (enabled && authenticated && now != null) {
      for (final peer in peers) {
        final id = peer['peerId'], expires = peer['expiresNanos'];
        final lat = peer['latitude'],
            lon = peer['longitude'],
            accuracy = peer['accuracy'];
        if (id is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(id) ||
            expires is! int ||
            expires <= now ||
            expires - now > 60000000000 ||
            lat is! num ||
            lon is! num ||
            accuracy is! num ||
            !lat.isFinite ||
            !lon.isFinite ||
            !accuracy.isFinite ||
            lat.abs() > 90 ||
            lon.abs() > 180 ||
            accuracy <= 0 ||
            accuracy > 100 ||
            peer['name'] is! String ||
            peer['chapterId'] is! String ||
            peer['chapterName'] is! String) {
          continue;
        }
        final statuses = peer['status'];
        if (statuses is! Map || !statuses.values.contains('authenticated')) {
          continue;
        }
        final channels = (peer['channels'] as List? ?? const [])
            .whereType<String>()
            .where((s) => statuses[s] == 'authenticated')
            .toSet();
        if (channels.isEmpty) continue;
        final observed = DateTime.tryParse(peer['observedAt'] as String? ?? '');
        if (observed == null) continue;
        rows.add(
          NearbyMember(
            id: 'local-$id',
            peerId: id,
            memberId: peer['memberId'] is String
                ? peer['memberId'] as String
                : null,
            local: true,
            channels: channels,
            availabilityStatus:
                validAvailabilityStatus(peer['availabilityStatus'])
                ? peer['availabilityStatus'] as String
                : null,
            name: peer['name'] as String,
            chapterId: peer['chapterId'] as String,
            chapterName: peer['chapterName'] as String,
            latitude: lat.toDouble(),
            longitude: lon.toDouble(),
            accuracy: accuracy.toDouble(),
            observedAt: observed,
            expiresAt: _wall().add(
              Duration(microseconds: (expires - now) ~/ 1000),
            ),
            expiry: NearbyDeadline(_clock.epoch, expires),
          ),
        );
      }
    }
    _localRows = rows;
    _checkSelection();
    _notify();
  }

  NearbySearch? _search;
  NearbyFailure? error;
  int? _lastSearch, _lastPublish;
  DateTime? _lastPublishedFix;
  final Map<String, NearbyPresence> _leases = {};
  final Set<String> _uncertain = {};
  final Map<String, NearbyDeadline> _retry = {};
  NearbyDeadline? _hideUntil;
  String? selectedId;
  MemberProfile? _profile;
  NearbyDeadline? _profileExpiry;
  NearbyFailure? profileError;
  bool profileBusy = false;
  bool _restoreOpenProfile = false;
  String? _profileResetReason;
  Map<String, Object?> get profileDiagnostics => {
    'profileSelected': selectedId != null,
    'profileResumePending': _restoreOpenProfile,
    'profileResetReason': _profileResetReason,
    'profileForeground': _foreground,
  };

  bool get fresh {
    final p = position, now = _clock.nowNanos;
    if (p == null ||
        now == null ||
        _fixReceived == null ||
        _fixInitialAge == null ||
        !identical(_fixEpoch, _clock.epoch) ||
        now < _fixReceived! ||
        !p.accuracy.isFinite ||
        p.accuracy <= 0 ||
        p.accuracy > 100) {
      return false;
    }
    final age = _fixInitialAge! + (now - _fixReceived!);
    return age >= -10000000000 && age <= 60000000000;
  }

  bool get inaccurate =>
      position != null &&
      (!position!.accuracy.isFinite ||
          position!.accuracy <= 0 ||
          position!.accuracy > 100);
  bool get visible {
    final state = _leases[_token];
    return _foreground &&
        fresh &&
        requestedVisible &&
        state?.visible == true &&
        state?.expiry?.valid(_clock) == true;
  }

  bool get hidePending => _hideUntil?.valid(_clock) ?? false;
  List<NearbyMember> get members {
    if (!_foreground || !fresh || !authenticated) return const [];
    final merged = <String, NearbyMember>{};
    for (final m in [
      ...(_searchEnabled ? _rows : const <NearbyMember>[]),
      ..._localRows,
    ]) {
      if (!m.expiry.valid(_clock) ||
          !nearbyInRadius(m.distanceFrom(position!), radius)) {
        continue;
      }
      final key = m.peerId ?? m.id;
      final old = merged[key];
      if (old == null) {
        merged[key] = m;
        continue;
      }
      final best = m.observedAt.isAfter(old.observedAt) ? m : old;
      merged[key] = best.withExpiry(
        best.expiry,
        via: {...old.channels, ...m.channels},
      );
    }
    return List.unmodifiable(merged.values);
  }

  MemberProfile? get selectedProfile {
    if (_profile == null ||
        !_foreground ||
        !fresh ||
        !(_profileExpiry?.valid(_clock) ?? false) ||
        (!selectedId.toString().startsWith('local-') &&
            !(_search?.expiry.valid(_clock) ?? false)) ||
        !members.any((m) => m.id == selectedId)) {
      return null;
    }
    return _profile;
  }

  bool approximate(NearbyMember m) =>
      position != null &&
      m.distanceFrom(position!) + position!.accuracy + m.accuracy >= radius;
  bool _current(int g, String token) =>
      !_disposed &&
      _foreground &&
      _searchEnabled &&
      g == _generation &&
      token == _token;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final task = _mutations.then((_) => action());
    _mutations = task.catchError((Object _) {});
    return task;
  }

  bool _blocked(String operation) => _retry[operation]?.valid(_clock) ?? false;
  void _backoff(String operation, Duration delay) {
    final now = _clock.nowNanos;
    if (now != null) {
      _retry[operation] = NearbyDeadline(
        _clock.epoch,
        now + delay.inMicroseconds * 1000,
      );
    }
  }

  void _clearResults({
    String reason = 'context',
    String? restoreOpenProfileAfter,
  }) {
    final selected = selectedId;
    _rows = const [];
    _search = null;
    clearSelection(notify: false, reason: restoreOpenProfileAfter ?? reason);
    if (restoreOpenProfileAfter != null && selected != null) {
      // Keep only the user's open target, never its contact fields or a request.
      // The next fresh, authorized presence must validate it again.
      selectedId = selected;
      _restoreOpenProfile = true;
      _profileResetReason = restoreOpenProfileAfter;
    }
  }

  void _stopSharing({bool cleanup = true}) {
    requestedVisible = false;
    _activationPending = false;
    final token = _token;
    if (cleanup &&
        !_handoff &&
        token != null &&
        (_leases[token]?.owned == true || _uncertain.contains(token))) {
      _markPending(token);
      unawaited(_enqueue(() => _cleanup(token)));
    }
  }

  void _markPending(String token) {
    final now = _clock.nowNanos;
    if (now == null) return;
    // Use the full maximum server TTL for an ambiguous mutation, never an old
    // lease's shorter deadline as proof that a possibly renewed lease ended.
    _hideUntil = _uncertain.contains(token)
        ? NearbyDeadline(_clock.epoch, now + 120000000000)
        : _leases[token]?.expiry;
  }

  void _sessionChanged() {
    final next = _members.session?.token;
    if (next == _token) {
      if ((_members.error == ProfileFailure.forbidden ||
              _members.error == ProfileFailure.chapterSelection) &&
          (requestedVisible ||
              _rows.isNotEmpty ||
              _localRows.isNotEmpty ||
              _profile != null)) {
        _generation++;
        _stopSharing();
        _clearResults(reason: 'permission');
        _localRows = const [];
        error = NearbyFailure.forbidden;
        _notify();
      }
      return;
    }
    if (_automatic) {
      _autoDesired = false;
      _searchEnabled = false;
    }
    _stopSharing();
    _token = next;
    _localRows = const [];
    _generation++;
    _clearResults(reason: 'session');
    _lastSearch = null;
    _lastPublish = null;
    _lastPublishedFix = null;
    _retry.clear();
    error = null;
    _notify();
    if (next != null) unawaited(refresh(force: true));
  }

  void updatePosition(DevicePosition? value) {
    if (_disposed) return;
    final wasFresh = fresh;
    if (!identical(position, value)) {
      position = value;
      _fixReceived = _clock.nowNanos;
      _fixEpoch = _clock.epoch;
      _fixInitialAge = value == null
          ? null
          : value.elapsedRealtimeNanos != null && _fixReceived != null
          ? _fixReceived! - value.elapsedRealtimeNanos!
          : _wall().difference(value.timestamp).inMicroseconds * 1000;
    }
    if (!fresh) {
      _losePosition();
      return;
    }
    if (members.length != _rows.length) {
      _rows = _rows.where((m) => m.expiry.valid(_clock)).toList();
      _checkSelection();
      _notify();
    }
    if (!wasFresh || _lastSearch == null) unawaited(refresh(force: true));
    _ensureAutomatic();
  }

  void _losePosition() {
    final changed = requestedVisible || _rows.isNotEmpty || selectedId != null;
    _generation++;
    _stopSharing();
    _clearResults(restoreOpenProfileAfter: 'position');
    if (changed) _notify();
  }

  void setForeground(bool active) {
    if (_foreground == active) return;
    _foreground = active;
    if (!active) {
      _timer?.cancel();
      _timer = null;
    } else if (_timersEnabled) {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
    _generation++;
    if (_automatic && _autoDesired) {
      // The native service takes over the same account's existing lease.
      requestedVisible = false;
      _activationPending = false;
    } else {
      _stopSharing();
    }
    _clearResults(restoreOpenProfileAfter: 'lifecycle');
    if (active) _checkSelection();
    if (!_automatic) _lastSearch = null;
    // An open login attempt must not survive a backgrounded confirmation UI.
    if (!active) _members.cancelReplacement();
    _notify();
    if (active) {
      _ensureAutomatic();
      unawaited(refresh(force: true));
    }
  }

  Future<void> setVisible(bool enabled) async {
    if (_disposed || !authenticated) return;
    _generation++;
    error = null;
    if (!enabled) {
      final token = _token!;
      _clearResults(reason: 'visibility');
      _stopSharing(cleanup: false);
      _markPending(token);
      _notify();
      await _enqueue(() => _cleanup(token));
      return;
    }
    final now = _clock.nowNanos;
    final tooSoon =
        now != null &&
        _lastPublish != null &&
        now - _lastPublish! < 30000000000;
    if (!_foreground || !fresh || _blocked('publish') || tooSoon) {
      requestedVisible = false;
      error = inaccurate
          ? NearbyFailure.inaccurate
          : !fresh
          ? NearbyFailure.position
          : NearbyFailure.rateLimited;
      _notify();
      return;
    }
    requestedVisible = true;
    _activationPending = true;
    _notify();
    await refresh(force: true);
  }

  Future<void> _cleanup(String token) async {
    if (_blocked('delete:$token')) return;
    try {
      var state = _leases[token];
      if (_automatic || _uncertain.contains(token)) {
        state = await _api.presence(token);
      }
      if (state?.owned == true && state?.leaseId != null) {
        _uncertain.add(token);
        final result = await _api.hide(token, control: state!.control);
        _leases[token] = result;
      }
      _uncertain.remove(token);
      if (token == _token) _hideUntil = null;
    } on NearbyException catch (e) {
      if (e.failure == NearbyFailure.rateLimited) {
        _backoff('delete:$token', e.retryAfter ?? const Duration(seconds: 60));
        _uncertain.remove(token);
      }
      if (e.failure == NearbyFailure.expired) {
        _leases.remove(token);
        _uncertain.remove(token);
        if (token == _token) {
          _hideUntil = null;
          await _members.rejectSession(ProfileFailure.expired);
        }
      } else if (token == _token && !_disposed) {
        error = e.failure;
        // A conflict is read back but the rejected DELETE is never replayed.
        if (e.failure == NearbyFailure.conflict) {
          try {
            _leases[token] = await _api.presence(token);
          } on NearbyException catch (_) {}
        }
      }
    } catch (_) {
      if (token == _token && !_disposed) error = NearbyFailure.network;
    }
    _notify();
  }

  void setRadius(int value) {
    if (![500, 1000, 5000].contains(value)) {
      throw ArgumentError.value(value, 'radius');
    }
    if (radius == value) return;
    radius = value;
    _generation++;
    _clearResults(reason: 'radius');
    if (!_automatic) _lastSearch = null;
    _notify();
    unawaited(refresh(force: true));
  }

  void tick() {
    if (_disposed) return;
    _ensureAutomatic();
    if (!fresh) {
      if (requestedVisible || _rows.isNotEmpty || _profile != null) {
        _losePosition();
      }
    } else {
      _rows = _rows.where((m) => m.expiry.valid(_clock)).toList();
      final state = _leases[_token];
      if (requestedVisible &&
          !_activationPending &&
          state?.expiry?.valid(_clock) != true) {
        _stopSharing();
      }
      _checkSelection();
      final now = _clock.nowNanos;
      if (now != null &&
          (_lastSearch == null || now - _lastSearch! >= 30000000000)) {
        unawaited(refresh());
      }
    }
    // Rebuild expiry-dependent widgets even when a delayed callback missed the
    // exact boundary; getters also check the clock directly before each use.
    _notify();
  }

  Future<void> refresh({bool force = false}) {
    if (_refreshing != null) {
      if (force) _refreshAgain = true;
      return _refreshing!;
    }
    final task = _refresh(force);
    _refreshing = task;
    return task.whenComplete(() {
      _refreshing = null;
      if (_refreshAgain && !_disposed) {
        _refreshAgain = false;
        unawaited(refresh(force: true));
      }
    });
  }

  Future<void> _refresh(bool force) async {
    if (_disposed ||
        !_foreground ||
        !_searchEnabled ||
        !authenticated ||
        !fresh) {
      return;
    }
    final g = _generation, token = _token!, range = radius;
    var publishFailed = false;
    busy = true;
    _notify();
    try {
      if (requestedVisible && !_blocked('publish')) {
        await _enqueue(() async {
          if (!_current(g, token) || !fresh || !requestedVisible) return;
          var activating = _activationPending;
          var state = _leases[token];
          final now = _clock.nowNanos;
          if (now == null) return;
          if (!activating &&
              (_lastPublish != null && now - _lastPublish! < 30000000000 ||
                  _lastPublishedFix != null &&
                      !position!.timestamp.isAfter(_lastPublishedFix!))) {
            return;
          }
          // Consume click intent before sending; failures never repeat activate.
          _activationPending = false;
          try {
            if (activating) {
              state = await _api.presence(token);
              _leases[token] = state;
              if (!_current(g, token) || !fresh || !requestedVisible) return;
              if (state.owned && _automatic && _autoDesired) {
                activating = false;
              } else if (state.owned) {
                throw const NearbyException(NearbyFailure.conflict);
              }
            }
            if (state == null || !state.canPublish) {
              throw const NearbyException(NearbyFailure.forbidden);
            }
            if (!activating &&
                (state.expiry?.valid(_clock) != true ||
                    state.leaseId == null)) {
              throw const NearbyException(NearbyFailure.conflict);
            }
            final point = position!;
            _lastPublish = _clock.nowNanos;
            _lastPublishedFix = point.timestamp;
            _uncertain.add(token);
            final result = await _api.publish(
              token,
              point,
              control: state.control,
              leaseId: state.leaseId,
              activate: activating,
            );
            _leases[token] = result;
            _uncertain.remove(token);
            if (!_current(g, token) || !requestedVisible || !fresh) {
              if (!_handoff) {
                _markPending(token);
                unawaited(_enqueue(() => _cleanup(token)));
              }
              return;
            }
            if (!result.owned || result.expiry?.valid(_clock) != true) {
              throw const NearbyException(NearbyFailure.conflict);
            }
            _hideUntil = null;
          } on NearbyException catch (e) {
            publishFailed = true;
            final ambiguous =
                e.failure == NearbyFailure.network ||
                e.failure == NearbyFailure.invalidResponse ||
                e.failure == NearbyFailure.unavailable;
            if (!ambiguous) _uncertain.remove(token);
            if (_current(g, token)) {
              await _failure(e, 'publish');
              _stopSharing(cleanup: ambiguous);
              if (!ambiguous) _markPending(token);
            } else if (_uncertain.contains(token) && !_handoff) {
              _markPending(token);
              unawaited(_enqueue(() => _cleanup(token)));
            }
          }
        });
      }
      if (!_current(g, token) || !fresh || _blocked('search')) return;
      final now = _clock.nowNanos;
      if ((!force || _automatic) &&
          now != null &&
          _lastSearch != null &&
          now - _lastSearch! < 30000000000) {
        return;
      }
      _lastSearch = now;
      final point = position!;
      try {
        final result = await _api.search(token, point, range);
        if (!_current(g, token) || !fresh) return;
        final previous = _search;
        final same = previous?.id == result.id;
        final deadline = same
            ? previous!.expiry.earlier(result.expiry)
            : result.expiry;
        if (!deadline.valid(_clock)) {
          _clearResults(reason: 'search_expired');
          error = NearbyFailure.searchExpired;
          return;
        }
        final old = {for (final m in _rows) m.id: m};
        _search = NearbySearch(
          result.id,
          result.expiresAt,
          deadline,
          result.members,
        );
        _rows = List.unmodifiable(
          result.members
              .map((m) {
                final prior = old[m.id];
                return same && prior?.expiresAt == m.expiresAt
                    ? m.withExpiry(prior!.expiry.earlier(m.expiry))
                    : m;
              })
              .where(
                (m) =>
                    m.expiry.valid(_clock) &&
                    nearbyInRadius(m.distanceFrom(position!), radius),
              ),
        );
        final id = selectedId;
        final selected = _rows.where((m) => m.id == id).firstOrNull;
        final changed =
            selected != null && old[id]?.revision != selected.revision;
        _checkSelection();
        if ((!same || changed) && id != null && !id.startsWith('local-')) {
          _selectionGeneration++;
          _profile = null;
          _profileExpiry = null;
          profileBusy = false;
          if (selected != null) unawaited(loadProfile(selected));
        }
        if (!publishFailed) error = null;
      } on NearbyException catch (e) {
        if (_current(g, token)) await _failure(e, 'search');
      }
    } catch (_) {
      if (_current(g, token)) error = NearbyFailure.invalidResponse;
    } finally {
      if (!_disposed) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> _failure(NearbyException e, String operation) async {
    error = e.failure;
    if (e.failure == NearbyFailure.rateLimited) {
      _backoff(operation, e.retryAfter ?? const Duration(seconds: 60));
    } else if (_automatic &&
        !{
          NearbyFailure.expired,
          NearbyFailure.forbidden,
          NearbyFailure.chapterSelection,
        }.contains(e.failure)) {
      _backoff(operation, const Duration(seconds: 30));
    }
    if (e.failure == NearbyFailure.expired ||
        e.failure == NearbyFailure.forbidden ||
        e.failure == NearbyFailure.chapterSelection) {
      _generation++;
      _stopSharing(cleanup: e.failure != NearbyFailure.expired);
      _clearResults(reason: 'permission');
      await _members.rejectSession(
        e.failure == NearbyFailure.expired
            ? ProfileFailure.expired
            : e.failure == NearbyFailure.chapterSelection
            ? ProfileFailure.chapterSelection
            : ProfileFailure.forbidden,
      );
    }
  }

  void _checkSelection() {
    final selected = members.where((m) => m.id == selectedId).firstOrNull;
    if (_restoreOpenProfile && selected?.local == true && !profileBusy) {
      unawaited(loadProfile(selected!));
      return;
    }
    // A new authenticated fix renews presence, not the fetched contact fields.
    // Refresh only the open profile when its original grant expires.
    if (selected?.local == true &&
        _profileExpiry != null &&
        !_profileExpiry!.valid(_clock) &&
        !profileBusy) {
      unawaited(_loadLocalProfile(selected!));
      return;
    }
    if (selectedId != null &&
        (!members.any((m) => m.id == selectedId) ||
            (!selectedId.toString().startsWith('local-') &&
                !(_search?.expiry.valid(_clock) ?? false)) ||
            _profileExpiry != null && !_profileExpiry!.valid(_clock))) {
      _selectionGeneration++;
      _profile = null;
      _profileExpiry = null;
      profileBusy = false;
      profileError = NearbyFailure.profileUnavailable;
    }
  }

  Future<void> loadProfile(NearbyMember member) async {
    if (member.local) {
      await _loadLocalProfile(member);
      return;
    }
    final search = _search;
    if (_disposed ||
        !_foreground ||
        !authenticated ||
        !fresh ||
        _blocked('detail') ||
        search == null ||
        !search.expiry.valid(_clock) ||
        !members.any((m) => m.id == member.id)) {
      return;
    }
    final g = _generation, token = _token!, selection = ++_selectionGeneration;
    _restoreOpenProfile = false;
    selectedId = member.id;
    _profile = null;
    _profileExpiry = null;
    profileError = null;
    profileBusy = true;
    _notify();
    try {
      final result = await _api.profile(token, member, searchId: search.id);
      if (!_current(g, token) ||
          selection != _selectionGeneration ||
          selectedId != member.id ||
          _search?.id != search.id ||
          !search.expiry.valid(_clock) ||
          !members.any(
            (m) => m.id == member.id && m.revision == member.revision,
          )) {
        return;
      }
      final expiry = result.expiry
          .earlier(search.expiry)
          .earlier(member.expiry);
      if (!expiry.valid(_clock)) {
        profileError = NearbyFailure.profileUnavailable;
        return;
      }
      _profileExpiry = expiry;
      _profile = result.profile;
    } on NearbyException catch (e) {
      if (_current(g, token) && selection == _selectionGeneration) {
        profileError = e.failure;
        if (e.failure == NearbyFailure.rateLimited) {
          _backoff('detail', e.retryAfter ?? const Duration(seconds: 60));
        }
        if (e.failure == NearbyFailure.expired ||
            e.failure == NearbyFailure.forbidden ||
            e.failure == NearbyFailure.chapterSelection) {
          await _failure(e, 'detail');
        }
        if (e.failure == NearbyFailure.searchExpired) _search = null;
        if (e.failure == NearbyFailure.profileUnavailable) {
          _rows = _rows.where((m) => m.id != member.id).toList();
        }
      }
    } catch (_) {
      if (_current(g, token) && selection == _selectionGeneration) {
        profileError = NearbyFailure.invalidResponse;
      }
    } finally {
      if (!_disposed && selection == _selectionGeneration) {
        profileBusy = false;
        _notify();
      }
    }
  }

  Future<void> _loadLocalProfile(NearbyMember member) async {
    final loader = localProfileLoader;
    if (_disposed ||
        !_foreground ||
        !authenticated ||
        !fresh ||
        loader == null ||
        member.peerId == null ||
        !members.any((m) => m.id == member.id)) {
      return;
    }
    final token = _token, selection = ++_selectionGeneration;
    _restoreOpenProfile = false;
    selectedId = member.id;
    _profile = null;
    _profileExpiry = null;
    profileError = null;
    profileBusy = true;
    _notify();
    try {
      final profile = await loader(member.peerId!);
      if (_disposed ||
          token != _token ||
          selection != _selectionGeneration ||
          !members.any((m) => m.id == member.id && m.expiry.valid(_clock))) {
        diagnosticEvent?.call("profile_discarded", member.peerId);
        return;
      }
      final current = members.where((m) => m.id == member.id).first;
      _profile = profile;
      _profileExpiry = current.expiry;
      diagnosticEvent?.call("profile_displayed", member.peerId);
    } catch (_) {
      if (!_disposed && token == _token && selection == _selectionGeneration) {
        profileError = NearbyFailure.profileUnavailable;
      }
    } finally {
      if (!_disposed && selection == _selectionGeneration) {
        profileBusy = false;
        _notify();
      }
    }
  }

  void clearSelection({bool notify = true, String reason = 'closed'}) {
    if (selectedId != null) {
      diagnosticEvent?.call(
        reason == 'closed' ? 'profile_closed' : 'context_$reason',
        members.where((m) => m.id == selectedId).firstOrNull?.peerId,
      );
    }
    _selectionGeneration++;
    selectedId = null;
    _profile = null;
    _profileExpiry = null;
    profileError = null;
    profileBusy = false;
    _restoreOpenProfile = false;
    _profileResetReason = reason;
    if (notify) _notify();
  }

  @override
  void dispose() {
    _members.removeListener(_sessionChanged);
    _stopSharing(cleanup: !(_automatic && _autoDesired));
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _clearResults();
    super.dispose();
  }
}
