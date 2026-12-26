import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../nearby/nearby_clock.dart';
import 'appbase_api.dart';
import 'chapter_directory_api.dart';
import 'member_photo.dart';
import 'member_profiles.dart';
import 'member_sync.dart' show validAccountId;
import 'members_controller.dart';

/// A separate, process-local reader. Never writes the own roster or its vault.
/// Cached private data is displayed only after a fresh personal access check.
class ChapterDirectoryController extends ChangeNotifier {
  ChapterDirectoryController(
    this._owner,
    this._api, {
    NearbyClock? clock,
    ProfilePhotoLoader? photoLoader,
    bool automaticPolling = true,
  }) : _clock = clock ?? NearbyClock.system,
       _photoLoader = photoLoader ?? ProfilePhotoLoader() {
    _owner.addListener(_sessionChanged);
    if (automaticPolling) {
      _poll = Timer.periodic(accessPollInterval, (_) {
        if (_foreground && _owner.authenticated) unawaited(refresh());
      });
    }
    _sessionChanged();
  }
  static const accessPollInterval = Duration(seconds: 45);
  static const accessLifetime = Duration(seconds: 60);
  static const maximumChapters = 4;
  static const maximumPhotoBytes = 16 * 1024 * 1024;
  final MembersController _owner;
  final ChapterDirectoryApi _api;
  final NearbyClock _clock;
  final ProfilePhotoLoader _photoLoader;
  final Map<String, ChapterDirectorySnapshot> _cache = {};
  final Map<String, Uint8List> _photos = {};
  final Map<String, Future<Uint8List?>> _photoRequests = {};
  Timer? _poll;
  Timer? _accessExpiry;
  bool _disposed = false;
  bool _foreground = true;
  int _generation = 0;
  int _photoGeneration = 0;
  int _photoRefresh = 0;
  String? _token;
  String? _accountId;
  int? _grantRevision;
  bool _allowed = false;
  bool? _personalGrant;
  NearbyDeadline? _accessUntil;
  NearbyDeadline? _retryUntil;
  String? _chapterId;
  ChapterDirectorySnapshot? _visible;
  Future<void>? _pending;
  bool busy = false;
  ProfileFailure? error;

  bool get canOpen =>
      !_disposed &&
      _foreground &&
      _allowed &&
      _owner.session?.token == _token &&
      _owner.session?.accountId == _accountId &&
      (_accessUntil?.valid(_clock) ?? false);

  /// An authoritative grant decision; transient network/foreground loss is unknown.
  bool? get personalGrant => _personalGrant;

  String? get chapterId => _chapterId;
  ChapterDirectorySnapshot? get snapshot => canOpen ? _visible : null;
  bool canUseProfile(MemberProfile member) =>
      snapshot?.members.chapterId == _chapterId &&
      (snapshot?.members.members.any((current) => identical(current, member)) ??
          false);
  Future<String?> loadAvailability(MemberProfile member) async {
    final generation = _generation;
    if (!canOpen) return null;
    final value = await _owner.loadAvailability(member);
    return canOpen && generation == _generation ? value : null;
  }

  /// Changes only after a validated roster, so failed photos can retry without
  /// interrupting visible or pending photos when an access check starts.
  String? get photoRevision {
    final value = snapshot;
    return value == null
        ? null
        : jsonEncode([
            value.accountId,
            value.members.chapterId,
            value.grantRevision,
            value.snapshotId,
            _photoGeneration,
            _photoRefresh,
          ]);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _clearPrivate() {
    ++_photoGeneration;
    _visible = null;
    _cache.clear();
    _photos.clear();
    _photoRequests.clear();
  }

  void _setAccessDeadline(NearbyDeadline? deadline) {
    _accessExpiry?.cancel();
    _accessUntil = deadline;
    final now = _clock.nowNanos;
    if (deadline == null || now == null) return;
    final remaining = deadline.nanos - now;
    _accessExpiry = Timer(
      Duration(microseconds: remaining > 0 ? (remaining + 999) ~/ 1000 : 0),
      () {
        if (_disposed || !identical(_accessUntil, deadline)) return;
        if (deadline.valid(_clock)) {
          _setAccessDeadline(deadline);
          return;
        }
        _setAccessDeadline(null);
        _clearPrivate();
        error = ProfileFailure.unavailable;
        _changed();
      },
    );
  }

  bool _current(int generation, AppBaseSession expected) =>
      !_disposed &&
      _foreground &&
      generation == _generation &&
      _owner.session?.token == expected.token &&
      _owner.session?.accountId == expected.accountId;

  void _sessionChanged() {
    final session = _owner.session;
    if (session?.token == _token && session?.accountId == _accountId) return;
    ++_generation;
    _pending = null;
    _token = session?.token;
    _accountId = session?.accountId;
    _allowed = false;
    _grantRevision = null;
    _personalGrant = null;
    _setAccessDeadline(null);
    _retryUntil = null;
    busy = false;
    error = null;
    _clearPrivate();
    _changed();
    if (session != null && _foreground) unawaited(refresh());
  }

  Future<void> openChapter(String chapterId) {
    if (!validAccountId(chapterId)) {
      throw const FormatException('invalid_chapter_id');
    }
    ++_generation;
    ++_photoGeneration;
    _photoRequests.clear();
    _pending = null;
    _visible = null;
    _chapterId = chapterId;
    error = (_retryUntil?.valid(_clock) ?? false)
        ? ProfileFailure.rateLimited
        : null;
    return refresh();
  }

  void closeChapter() {
    ++_generation;
    ++_photoGeneration;
    _photoRequests.clear();
    _pending = null;
    _chapterId = null;
    _visible = null;
    busy = false;
    error = null;
    _changed();
  }

  void setForeground(bool foreground) {
    if (_disposed || _foreground == foreground) return;
    _foreground = foreground;
    ++_generation;
    _pending = null;
    _setAccessDeadline(null);
    _clearPrivate();
    busy = false;
    _changed();
    if (foreground && _owner.authenticated) unawaited(refresh());
  }

  Future<void> refresh() {
    if (_disposed || !_foreground || _owner.session == null) {
      return Future.value();
    }
    if (_retryUntil?.valid(_clock) ?? false) return Future.value();
    if (_pending case final pending?) return pending;
    final generation = ++_generation;
    final session = _owner.session!;
    final task = _refresh(generation, session);
    _pending = task;
    return task;
  }

  Future<void> _refresh(int generation, AppBaseSession session) async {
    busy = true;
    // A routine recheck may keep the last validated projection until its own
    // deadline. Capabilities alone must never extend an old roster's lifetime.
    if (!canOpen) {
      _clearPrivate();
      _setAccessDeadline(null);
    }
    _changed();
    final started = _clock.nowNanos;
    final epoch = _clock.epoch;
    NearbyDeadline? validatedAccess;
    try {
      final capabilities = await _api.capabilities(session.token);
      if (!_current(generation, session)) return;
      final now = _clock.nowNanos;
      if (capabilities.accountId != session.accountId ||
          started == null ||
          now == null ||
          now < started ||
          !identical(epoch, _clock.epoch) ||
          now - started >= accessLifetime.inMicroseconds * 1000) {
        throw const ProfileException(ProfileFailure.invalidResponse);
      }
      if (_grantRevision != capabilities.grantRevision) {
        _clearPrivate();
        _setAccessDeadline(null);
        _changed();
      }
      _grantRevision = capabilities.grantRevision;
      _allowed = capabilities.chapterMembersAllowed;
      _personalGrant = _allowed;
      final deadline = NearbyDeadline(
        epoch,
        started + accessLifetime.inMicroseconds * 1000,
      );
      error = null;
      _retryUntil = null;
      if (!_allowed) {
        _clearPrivate();
        _setAccessDeadline(null);
        _changed();
        return;
      }
      validatedAccess = deadline;
      final chapter = _chapterId;
      if (chapter == null) {
        _setAccessDeadline(deadline);
        return;
      }
      final key = jsonEncode([
        'https://${AppBaseProfileApi.host}',
        session.accountId,
        chapter,
        _grantRevision,
      ]);
      // Fresh consented projection on every opening and visible access poll.
      // A capabilities check alone cannot detect per-profile/Chapter revocation.
      final value = await _api.members(session.token, chapter);
      if (!_current(generation, session)) return;
      if (!deadline.valid(_clock) ||
          value.accountId != session.accountId ||
          value.members.chapterId != chapter ||
          value.grantRevision != _grantRevision) {
        throw const ProfileException(ProfileFailure.invalidResponse);
      }
      _cache.remove(key);
      _cache[key] = value;
      while (_cache.length > maximumChapters) {
        _cache.remove(_cache.keys.first);
      }
      final allowedPhotos = {
        for (final entry in _cache.values)
          for (final member in entry.members.members) ?_photoKey(member, entry),
      };
      _photos.removeWhere((key, _) => !allowedPhotos.contains(key));
      _photoRequests.removeWhere((key, _) => !allowedPhotos.contains(key));
      _visible = value;
      error = null;
      ++_photoRefresh;
      _setAccessDeadline(deadline);
    } on ProfileException catch (failure) {
      if (!_current(generation, session)) return;
      _clearPrivate();
      _personalGrant =
          failure.failure == ProfileFailure.expired ||
              failure.failure == ProfileFailure.forbidden &&
                  validatedAccess == null
          ? false
          : null;
      error = failure.failure;
      // An unavailable Chapter is distinct from a revoked account-wide grant.
      if (failure.failure == ProfileFailure.forbidden &&
          (validatedAccess?.valid(_clock) ?? false)) {
        _setAccessDeadline(validatedAccess);
      } else {
        _allowed = false;
        _setAccessDeadline(null);
      }
      if (failure.failure == ProfileFailure.rateLimited) {
        final now = _clock.nowNanos;
        if (now != null) {
          _retryUntil = NearbyDeadline(
            _clock.epoch,
            now +
                (failure.retryAfter ?? const Duration(seconds: 60))
                        .inMicroseconds *
                    1000,
          );
        }
      }
      if (failure.failure == ProfileFailure.expired) {
        unawaited(_owner.rejectSession(ProfileFailure.expired));
      }
    } catch (_) {
      if (!_current(generation, session)) return;
      _clearPrivate();
      _allowed = false;
      _setAccessDeadline(null);
      _personalGrant = null;
      error = ProfileFailure.invalidResponse;
    } finally {
      if (!_disposed && generation == _generation) {
        busy = false;
        _pending = null;
        _changed();
      }
    }
  }

  String? _photoKey(MemberProfile member, ChapterDirectorySnapshot value) =>
      member.photoUrl == null
      ? null
      : jsonEncode([
          'https://${AppBaseProfileApi.host}',
          value.accountId,
          value.members.chapterId,
          value.grantRevision,
          value.snapshotId,
          member.id,
          member.photoUrl,
        ]);

  bool _photoAllowed(String key) {
    final value = snapshot;
    return value != null &&
        value.members.members.any((member) => _photoKey(member, value) == key);
  }

  Future<Uint8List?> loadPhoto(MemberProfile member) async {
    final value = snapshot;
    if (value == null) return null;
    final key = _photoKey(member, value);
    if (key == null || !_photoAllowed(key)) return null;
    if (_photos[key] case final cached?) return cached;
    if (_photoRequests[key] case final task?) return task;
    final task = _loadPhoto(key, member);
    _photoRequests[key] = task;
    try {
      return await task;
    } finally {
      if (identical(_photoRequests[key], task)) _photoRequests.remove(key);
    }
  }

  Future<Uint8List?> _loadPhoto(String key, MemberProfile member) async {
    final generation = _photoGeneration;
    final bytes = await _photoLoader.load(member.photoUrl!);
    if (bytes == null ||
        _photoGeneration != generation ||
        !_photoAllowed(key)) {
      return null;
    }
    _photos[key] = bytes;
    var size = _photos.values.fold<int>(
      0,
      (total, bytes) => total + bytes.length,
    );
    while (size > maximumPhotoBytes && _photos.isNotEmpty) {
      size -= _photos.remove(_photos.keys.first)!.length;
    }
    return _photoAllowed(key) ? bytes : null;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _poll?.cancel();
    _accessExpiry?.cancel();
    _owner.removeListener(_sessionChanged);
    _clearPrivate();
    super.dispose();
  }
}
