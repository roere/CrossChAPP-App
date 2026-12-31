import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'appbase_api.dart';
import 'account_status_api.dart';
import 'member_profiles.dart';
import 'member_sync.dart';
import 'member_store.dart';
import 'member_photo.dart';
import '../local_connect/self_profile.dart';

/// A local committed projection and cursor; remote deltas replace whole profiles.
class MembersController extends ChangeNotifier {
  MembersController(
    this._api, {
    MemberStore? store,
    ProfilePhotoLoader? photoLoader,
  }) : _store = store ?? MemoryMemberStore(),
       _photoLoader = photoLoader ?? ProfilePhotoLoader();
  final ProfileApi _api;
  final MemberStore _store;
  final ProfilePhotoLoader _photoLoader;
  AppBaseSession? _session;
  String? get name => _session?.name;
  AppBaseSession? get session => _session;
  Future<String?> loadAvailability(MemberProfile member) async {
    final owner = _session;
    if (owner == null || !authenticated) return null;
    try {
      final value = await HttpAccountStatusApi().profile(owner, member.id);
      return !_disposed && _session?.token == owner.token ? value : null;
    } catch (_) {
      return null;
    }
  }

  MemberSnapshot? snapshot;
  SelfProfile? _selfProfile;
  SelfProfile? get selfProfile => _selfProfile;
  MemberProfile? get ownReleasedProfile {
    final own = _selfProfile, account = _session?.accountId;
    if (_disposed ||
        account == null ||
        own == null ||
        own.accountId != account ||
        {
          ProfileFailure.forbidden,
          ProfileFailure.expired,
          ProfileFailure.chapterSelection,
        }.contains(error)) {
      return null;
    }
    // A current chapter projection takes precedence over an older self cache,
    // including removed fields. Never fill gaps from the private owner record.
    if (snapshot != null && own.chapterId != null) return ownMember;
    final released = own.publicProfile;
    return released?.id == own.memberId ? released : null;
  }

  MemberProfile? get ownMember {
    final own = _selfProfile, state = snapshot, account = _session?.accountId;
    if (account == null ||
        own == null ||
        state == null ||
        own.accountId != account ||
        state.accountId != account ||
        own.chapterId == null ||
        own.chapterId != state.chapterId) {
      return null;
    }
    return state.members.where((m) => m.id == own.memberId).firstOrNull;
  }

  Future<void>? _ownProfileLoading;
  String? _ownProfileToken;

  /// Resolve the owner through the existing canonical self-profile contract.
  /// The existing chapter vault and image cache provide the portrait offline.
  Future<void> loadOwnProfile(SelfProfileApi api) {
    final session = _session;
    if (_disposed || session == null) return Future.value();
    if (_ownProfileLoading != null && _ownProfileToken == session.token) {
      return _ownProfileLoading!;
    }
    final task = _loadOwnProfile(api, session);
    _ownProfileLoading = task;
    _ownProfileToken = session.token;
    return task.whenComplete(() {
      if (identical(_ownProfileLoading, task)) {
        _ownProfileLoading = null;
        _ownProfileToken = null;
      }
    });
  }

  Future<void> _loadOwnProfile(
    SelfProfileApi api,
    AppBaseSession session,
  ) async {
    bool current() =>
        !_disposed &&
        _session?.token == session.token &&
        _session?.accountId == session.accountId;
    try {
      if (snapshot == null) await refresh(warmPhotos: false);
      if (!current() ||
          {
            ProfileFailure.forbidden,
            ProfileFailure.chapterSelection,
          }.contains(error)) {
        return;
      }
      if (!offline || _selfProfile == null) {
        final revision = selfProfileRevision;
        final own = await api.read(session);
        if (!current() || revision != selfProfileRevision) return;
        await rememberSelfProfile(session, own, revision);
      }
      final portrait = ownMember;
      if (current() && portrait != null) await loadPhoto(portrait);
    } on ProfileException catch (failure) {
      if (!current()) return;
      if (failure.failure == ProfileFailure.expired ||
          failure.failure == ProfileFailure.forbidden) {
        await rejectSession(failure.failure);
      } else if (failure.failure == ProfileFailure.chapterSelection) {
        await discardSelfProfile(failure: failure.failure);
      }
    } catch (_) {
      // An unavailable portrait must not replace a still valid session or cache.
    } finally {
      if (current()) notifyListeners();
    }
  }

  int selfProfileRevision = 0;
  void _forgetSelfProfile() {
    _selfProfile = null;
    selfProfileRevision++;
  }

  Future<void> discardSelfProfile({ProfileFailure? failure}) async {
    if (failure != null) error = failure;
    _forgetSelfProfile();
    if (!_disposed) notifyListeners();
    await _persist(snapshot, lastSyncAt);
  }

  Future<bool> rememberSelfProfile(
    AppBaseSession expected,
    SelfProfile value,
    int revision,
  ) async {
    var saved = false;
    bool current() =>
        !_disposed &&
        _session?.token == expected.token &&
        _session?.accountId == expected.accountId &&
        revision == selfProfileRevision;
    if (value.accountId != expected.accountId) {
      throw const FormatException('wrong_owner');
    }
    value.card.encode();
    await _queue(() async {
      if (!current()) return;
      // Merge into the last committed vault state inside the common write queue.
      // A concurrent member sync must never be overwritten by an older snapshot.
      final raw = await _store.read();
      if (!current() || raw == null) return;
      final state = jsonDecode(raw) as Map<String, dynamic>;
      final owner = state['session'] as Map<String, dynamic>;
      if (state['server'] != 'https://${AppBaseProfileApi.host}' ||
          owner['token'] != expected.token ||
          owner['account_id'] != expected.accountId) {
        return;
      }
      final savedSnapshot = state['snapshot'];
      final members = savedSnapshot == null
          ? null
          : MemberSyncResponse.fromJson(
              savedSnapshot as Map<String, dynamic>,
            ).apply(null, accountId: expected.accountId, requestedCursor: null);
      state['self_profile'] = value.toStored();
      final keys =
          members?.members
              .map((m) => _photoKey(m, members))
              .nonNulls
              .toList() ??
          <String>[];
      await _store.write(jsonEncode(state), keys);
      if (current()) {
        _selfProfile = value;
        saved = true;
      }
    });
    return saved;
  }

  ProfileFailure? error;
  bool busy = false;
  bool offline = false;
  DateTime? lastSyncAt;
  DateTime? retryAt;
  bool _disposed = false;
  int _generation = 0;
  Future<void>? _restoring;
  AppLoginAttempt? _replacement;
  void cancelReplacement() {
    _replacement?.cancel();
    _replacement = null;
  }

  Future<void> _writes = Future.value();
  final Map<String, Future<Uint8List?>> _photos = {};

  bool get authenticated => _session != null;
  bool canUseProfile(MemberProfile member) =>
      !_disposed &&
      authenticated &&
      snapshot?.accountId == _session!.accountId &&
      (snapshot?.members.any((current) => identical(current, member)) ?? false);
  bool _current(int generation) => !_disposed && generation == _generation;
  Future<void> _queue(Future<void> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> restore({bool loadMembers = true}) =>
      _restoring ??= _restore(loadMembers);
  Future<void> _restore(bool loadMembers) async {
    if (_disposed) return;
    final generation = ++_generation;
    busy = true;
    notifyListeners();
    try {
      final raw = await _store.read();
      if (!_current(generation) || raw == null) return;
      final state = jsonDecode(raw) as Map<String, dynamic>;
      final session = state['session'] as Map<String, dynamic>;
      if (state['version'] != 1 ||
          state['server'] != 'https://${AppBaseProfileApi.host}' ||
          session['token'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(session['token'] as String) ||
          !validAccountId(session['account_id']) ||
          session['name'] is! String) {
        throw const FormatException('invalid_local_session');
      }
      final restored = AppBaseSession(
        session['token'] as String,
        session['name'] as String,
        accountId: session['account_id'] as String,
      );
      final saved = state['snapshot'];
      final profiles = saved == null
          ? null
          : MemberSyncResponse.fromJson(
              saved as Map<String, dynamic>,
            ).apply(null, accountId: restored.accountId, requestedCursor: null);
      if (!_current(generation)) return;
      _session = restored;
      snapshot = profiles;
      final own = state['self_profile'];
      if (own != null) {
        _selfProfile = SelfProfile.fromStored(
          own as Map<String, dynamic>,
          restored.accountId,
        );
      }
      lastSyncAt = DateTime.tryParse(state['last_sync_at'] as String? ?? '');
      offline = true;
      notifyListeners();
      if (loadMembers) {
        await _fetch(generation);
      } else {
        await _validateSession(generation);
      }
    } catch (_) {
      if (_current(generation)) {
        _session = null;
        snapshot = null;
        _forgetSelfProfile();
        lastSyncAt = null;
        try {
          await _queue(_store.clear);
        } catch (_) {
          error = ProfileFailure.storage;
        }
      }
    } finally {
      if (_current(generation)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> login(
    String identifier,
    String password, {
    bool loadMembers = true,
    Future<bool> Function(AppLoginAttempt)? onReplacement,
    Future<void> Function(AppBaseSession)? beforeActivation,
  }) async {
    await restore();
    if (busy || _disposed || authenticated) return;
    if (retryAt != null && DateTime.now().isBefore(retryAt!)) {
      error = ProfileFailure.rateLimited;
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    busy = true;
    error = null;
    retryAt = null;
    notifyListeners();
    AppBaseSession? issued;
    try {
      try {
        issued = await _api.login(identifier, password);
      } on AppLoginAttempt catch (attempt) {
        _replacement = attempt;
        if (onReplacement == null || !attempt.valid) {
          throw const ProfileException(ProfileFailure.replacementExpired);
        }
        final confirmed = await onReplacement(attempt);
        if (!_current(generation) || !confirmed) return;
        if (!attempt.valid) {
          throw const ProfileException(ProfileFailure.replacementExpired);
        }
        issued = await _api.confirmReplacement(attempt);
      }
      if (!_current(generation)) {
        await _revoke(issued.token);
        return;
      }
      // Complete required account-bound acknowledgement before any listener can
      // start member discovery or diagnostics with the newly issued session.
      if (beforeActivation != null) {
        await beforeActivation(issued);
        if (!_current(generation)) {
          await _revoke(issued.token);
          return;
        }
      }
      await _queue(_store.clear);
      if (!_current(generation)) {
        await _revoke(issued.token);
        return;
      }
      _session = issued;
      snapshot = null;
      _forgetSelfProfile();
      lastSyncAt = null;
      offline = false;
      await _persist(null, null);
      if (_current(generation) && loadMembers) await _fetch(generation);
    } on ProfileException catch (failure) {
      if (_current(generation)) {
        error = failure.failure;
        if (failure.failure == ProfileFailure.rateLimited) {
          retryAt = DateTime.now().add(
            failure.retryAfter ?? const Duration(seconds: 60),
          );
        }
      }
    } catch (_) {
      if (_current(generation)) {
        _session = null;
        snapshot = null;
        _forgetSelfProfile();
        error = ProfileFailure.storage;
        try {
          await _queue(_store.clear);
        } catch (_) {}
      }
      if (issued != null) await _revoke(issued.token);
    } finally {
      cancelReplacement();
      if (_current(generation)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> validateSession() async {
    if (busy || _disposed || !authenticated) return;
    final generation = ++_generation;
    busy = true;
    notifyListeners();
    try {
      await _validateSession(generation);
    } finally {
      if (_current(generation)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _validateSession(int generation) async {
    try {
      final current = await _api.currentSession(_session!.token);
      if (!_current(generation)) return;
      if (current.accountId != _session!.accountId) {
        await rejectSession(ProfileFailure.expired);
        return;
      }
      _session = current;
      offline = false;
      error = null;
    } on ProfileException catch (failure) {
      if (!_current(generation)) return;
      if (failure.failure == ProfileFailure.expired ||
          failure.failure == ProfileFailure.forbidden) {
        await rejectSession(failure.failure);
      } else {
        offline = snapshot != null;
        error = failure.failure;
      }
    }
  }

  Future<void> rejectSession(ProfileFailure failure) async {
    if (_disposed) return;
    ++_generation;
    busy = false;
    error = failure;
    if (failure == ProfileFailure.expired) {
      _session = null;
      snapshot = null;
      _forgetSelfProfile();
      lastSyncAt = null;
      offline = false;
      _photos.clear();
      try {
        await _queue(_store.clear);
      } catch (_) {
        error = ProfileFailure.storage;
      }
    } else {
      try {
        await _discardProfiles();
      } catch (_) {
        error = ProfileFailure.storage;
      }
    }
    if (!_disposed) notifyListeners();
  }

  static const automaticRefreshInterval = Duration(hours: 1);

  /// Automatic roster checks reuse the committed account-bound projection for
  /// one hour. Session validation is separate and never inherits this delay.
  Future<void> refreshIfDue({DateTime? now}) async {
    final current = now ?? DateTime.now();
    final synced = lastSyncAt;
    if (snapshot != null &&
        snapshot?.accountId == _session?.accountId &&
        synced != null) {
      final age = current.difference(synced);
      if (!age.isNegative && age < automaticRefreshInterval) return;
    }
    await refresh();
  }

  Future<void> refresh({bool warmPhotos = true}) async {
    if (busy || _disposed || !authenticated) return;
    if (retryAt != null && DateTime.now().isBefore(retryAt!)) {
      error = ProfileFailure.rateLimited;
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await _fetch(generation, warmPhotos: warmPhotos);
    } finally {
      if (_current(generation)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _fetch(int generation, {bool warmPhotos = true}) async {
    try {
      var previous = snapshot;
      var cursor = previous?.cursor;
      MemberSyncResponse response;
      try {
        response = await _api.sync(_session!.token, cursor: cursor);
      } on ProfileException catch (failure) {
        if (failure.failure != ProfileFailure.resetRequired ||
            cursor == null ||
            !_current(generation)) {
          rethrow;
        }
        await _discardProfiles();
        if (!_current(generation)) return;
        notifyListeners();
        previous = null;
        cursor = null;
        response = await _api.sync(_session!.token);
      }
      if (!_current(generation) || snapshot?.cursor != cursor) return;
      final next = response.apply(
        previous,
        accountId: _session!.accountId,
        requestedCursor: cursor,
      );
      final syncedAt = DateTime.now().toUtc();
      final own = _selfProfile;
      if (own == null &&
          (response.full ||
              response.upserts.isNotEmpty ||
              response.deletedIds.isNotEmpty)) {
        selfProfileRevision++;
      }
      if (own != null) {
        final matching = next.members
            .where((m) => m.id == own.memberId)
            .firstOrNull;
        if ((own.chapterId != null && own.chapterId != next.chapterId) ||
            own.card.chapter != next.chapterName ||
            (response.full && matching == null) ||
            response.deletedIds.contains(own.memberId) ||
            (matching != null &&
                (own.card.name != matching.name ||
                    own.card.company != matching.company ||
                    own.card.phone != matching.phone ||
                    own.card.website != matching.website))) {
          _forgetSelfProfile();
        }
      }
      await _persist(next, syncedAt);
      if (!_current(generation)) return;
      snapshot = next;
      lastSyncAt = syncedAt;
      offline = false;
      error = null;
      retryAt = null;
      notifyListeners();
      if (warmPhotos) unawaited(_warmPhotos(generation, next));
    } on ProfileException catch (failure) {
      if (!_current(generation)) return;
      error = failure.failure;
      if (failure.failure == ProfileFailure.expired) {
        _session = null;
        snapshot = null;
        _forgetSelfProfile();
        lastSyncAt = null;
        offline = false;
        try {
          await _queue(_store.clear);
        } catch (_) {
          error = ProfileFailure.storage;
        }
      } else if ({
        ProfileFailure.forbidden,
        ProfileFailure.chapterSelection,
        ProfileFailure.resetRequired,
      }.contains(failure.failure)) {
        try {
          await _discardProfiles();
        } catch (_) {
          error = ProfileFailure.storage;
        }
      } else {
        offline = snapshot != null;
        if (failure.failure == ProfileFailure.rateLimited) {
          retryAt = DateTime.now().add(
            failure.retryAfter ?? const Duration(seconds: 60),
          );
        }
      }
    } on FormatException {
      if (_current(generation)) {
        error = ProfileFailure.invalidResponse;
        offline = snapshot != null;
      }
    } catch (_) {
      if (!_current(generation)) return;
      error = ProfileFailure.storage;
      try {
        await _discardProfiles();
      } catch (_) {}
    }
  }

  Future<void> _discardProfiles() async {
    snapshot = null;
    _forgetSelfProfile();
    lastSyncAt = null;
    offline = false;
    _photos.clear();
    try {
      await _persist(null, null);
    } catch (_) {
      await _queue(_store.clear);
      rethrow;
    }
  }

  String? _photoKey(MemberProfile member, MemberSnapshot? state) =>
      state?.accountId == null ||
          member.photoUrl == null ||
          member.updatedAt == null
      ? null
      : jsonEncode([
          'https://${AppBaseProfileApi.host}',
          state!.accountId,
          state.chapterId,
          member.id,
          member.updatedAt,
          member.photoUrl,
        ]);
  bool _photoAllowed(String key) =>
      !_disposed &&
      authenticated &&
      (snapshot?.members.any((member) => _photoKey(member, snapshot) == key) ??
          false);

  Future<Uint8List?> loadPhoto(MemberProfile member) async {
    final key = _photoKey(member, snapshot);
    if (key == null || !_photoAllowed(key)) return null;
    final pending = _photos[key];
    if (pending != null) return pending;
    final task = _loadPhoto(key, member);
    _photos[key] = task;
    try {
      return await task;
    } finally {
      if (identical(_photos[key], task)) _photos.remove(key);
    }
  }

  Future<Uint8List?> _loadPhoto(String key, MemberProfile member) async {
    try {
      final cached = await _store.readPhoto(key);
      if (!_photoAllowed(key)) return null;
      if (cached != null) return cached;
      if (offline) return null;
      final bytes = await _photoLoader.load(member.photoUrl!);
      if (bytes == null || !_photoAllowed(key)) return null;
      await _store.writePhoto(key, bytes);
      return _photoAllowed(key) ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _warmPhotos(int generation, MemberSnapshot state) async {
    var index = 0;
    Future<void> worker() async {
      while (_current(generation) &&
          identical(snapshot, state) &&
          index < state.members.length) {
        final member = state.members[index++];
        if (member.photoUrl != null) await loadPhoto(member);
      }
    }

    await Future.wait([worker(), worker()]);
  }

  Future<void> _persist(MemberSnapshot? value, DateTime? syncedAt) {
    final session = _session;
    if (session == null) return _queue(_store.clear);
    final keys =
        value?.members.map((m) => _photoKey(m, value)).nonNulls.toList() ??
        <String>[];
    return _queue(() async {
      if (_disposed || _session?.token != session.token) return;
      await _store.write(
        jsonEncode({
          'version': 1,
          'server': 'https://${AppBaseProfileApi.host}',
          'session': {
            'token': session.token,
            'name': session.name,
            'account_id': session.accountId,
          },
          'snapshot': value == null ? null : storedSnapshot(value),
          'last_sync_at': syncedAt?.toIso8601String(),
          'self_profile': _selfProfile?.toStored(),
        }),
        keys,
      );
    });
  }

  Future<void> logout() async {
    if (_disposed) return;
    final token = _session?.token;
    final generation = ++_generation;
    _session = null;
    snapshot = null;
    _forgetSelfProfile();
    lastSyncAt = null;
    _photos.clear();
    error = null;
    offline = false;
    busy = true;
    retryAt = null;
    notifyListeners();
    try {
      await _queue(_store.clear);
    } catch (_) {
      if (_current(generation)) error = ProfileFailure.storage;
    }
    if (token != null) {
      final revoked = await _revoke(token);
      if (_current(generation) && !revoked && error == null) {
        error = ProfileFailure.logout;
      }
    }
    if (_current(generation)) {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> _revoke(String token) async {
    try {
      await _api.logout(token);
      return true;
    } on ProfileException {
      return false;
    }
  }

  @override
  void dispose() {
    cancelReplacement();
    _disposed = true;
    _generation++;
    _session = null;
    snapshot = null;
    _forgetSelfProfile();
    _photos.clear();
    super.dispose();
  }
}
