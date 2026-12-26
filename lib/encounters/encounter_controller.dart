import 'dart:async';

import 'package:flutter/foundation.dart';

import '../members/appbase_api.dart';
import '../members/chapter_directory_api.dart';
import '../members/chapter_directory_controller.dart';
import '../members/member_photo.dart';
import '../members/member_profiles.dart';
import '../members/members_controller.dart';
import '../nearby/nearby_controller.dart';
import 'encounter_store.dart';

class EncounterEntry {
  EncounterEntry(Map<String, dynamic> row)
    : key = row['key'] as String,
      peerId = row['peerId'] as String?,
      memberId = row['memberId'] as String?,
      name = row['name'] as String,
      chapterId = row['chapterId'] as String,
      chapterName = row['chapterName'] as String,
      metAt = DateTime.fromMillisecondsSinceEpoch(row['metAt'] as int),
      unread = row['metAt'] != row['seenAt'],
      profile = row['profile'] is Map<String, dynamic>
          ? MemberProfile.fromJson(row['profile'] as Map<String, dynamic>)
          : null;
  final String key, name, chapterId, chapterName;
  final String? memberId, peerId;
  final DateTime metAt;
  final bool unread;
  final MemberProfile? profile;
  MemberProfile get card =>
      profile ?? MemberProfile(id: memberId ?? key, name: name);
}

/// Only authenticated, identified people enter history. Raw radio devices and
/// coordinates are never persisted. Full profiles are fetched only on selection.
class EncounterController extends ChangeNotifier {
  EncounterController(
    this.owner,
    this.directory,
    this.nearby,
    this.api, {
    EncounterStore? store,
    Future<EncounterConfig>? config,
    ProfilePhotoLoader? photos,
    bool polling = true,
  }) : _store = store ?? PlatformEncounterStore(),
       _configFuture = config ?? EncounterConfig.load(),
       _photos = photos ?? ProfilePhotoLoader() {
    owner.addListener(_changed);
    directory.addListener(_changed);
    nearby.addListener(_nearbyChanged);
    if (polling) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _changed());
    }
    _changed();
  }
  final MembersController owner;
  final ChapterDirectoryController directory;
  final NearbyController nearby;
  final ChapterDirectoryApi api;
  final EncounterStore _store;
  final Future<EncounterConfig> _configFuture;
  final ProfilePhotoLoader _photos;
  EncounterConfig? _config;
  Timer? _timer;
  bool _disposed = false, _running = false, _again = false;
  String? _account, _configured;
  bool? _grant;
  List<EncounterEntry> _entries = const [];
  bool failed = false;
  List<EncounterEntry> get entries => available ? _entries : const [];
  int get unreadCount => entries.where((e) => e.unread).length;
  bool get available =>
      !_disposed &&
      owner.authenticated &&
      directory.canOpen &&
      owner.session?.accountId == _account;
  Set<String> _present = const {};
  MemberProfile? _lastSelectedProfile;
  void _nearbyChanged() {
    final present = nearby.members
        .map((p) => p.memberId ?? p.peerId ?? p.id)
        .toSet();
    final profile = nearby.selectedProfile;
    if (setEquals(present, _present) &&
        identical(profile, _lastSelectedProfile)) {
      return;
    }
    _present = present;
    _lastSelectedProfile = profile;
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    unawaited(refresh());
  }

  Future<void> refresh() async {
    if (_disposed) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      _config ??= await _configFuture;
      if (_disposed) return;
      final session = owner.session;
      if (session?.accountId != _account) {
        final old = _account;
        _account = session?.accountId;
        _configured = null;
        _grant = null;
        _entries = const [];
        if (old != null) await _store.command(old, 'clear');
      }
      final account = _account;
      if (account == null) return;
      final decision = directory.personalGrant;
      if (decision != null && (_configured != account || _grant != decision)) {
        await _store.command(account, 'configure', {
          ..._config!.toJson(),
          'enabled': decision,
        });
        _configured = account;
        _grant = decision;
      }
      if (!available) return;
      final people = nearby.members
          .where((p) => p.peerId != null || p.memberId != null)
          .map(
            (p) => {
              'peerId': p.peerId,
              'memberId': p.memberId,
              'name': p.name,
              'chapterId': p.chapterId,
              'chapterName': p.chapterName,
            },
          )
          .toList();
      final result = await _store.command(
        account,
        people.isEmpty ? 'read' : 'observe',
        {'people': people},
      );
      if (_disposed ||
          owner.session?.accountId != account ||
          _account != account) {
        return;
      }
      _apply(result);
      final selected = nearby.selectedProfile;
      if (selected != null) {
        final e = _entries
            .where(
              (e) =>
                  e.memberId == selected.id &&
                  (e.profile == null ||
                      e.profile?.updatedAt != selected.updatedAt),
            )
            .firstOrNull;
        if (e != null) {
          await _store.command(account, 'profile', {
            'key': e.key,
            'profile': _publicFields(selected),
          });
        }
      }
      failed = false;
    } catch (_) {
      failed = true;
    } finally {
      _running = false;
      if (!_disposed) notifyListeners();
      if (_again && !_disposed) {
        _again = false;
        unawaited(refresh());
      }
    }
  }

  void _apply(Map<String, dynamic> result) {
    if (result['account'] != _account) return;
    final rows = (result['entries'] as Map<String, dynamic>).values;
    _entries =
        rows
            .map((r) => EncounterEntry(Map<String, dynamic>.from(r as Map)))
            .toList()
          ..sort((a, b) {
            final c = a.metAt.compareTo(b.metAt);
            return c != 0 ? c : a.key.compareTo(b.key);
          });
  }

  Future<void> markRead(List<EncounterEntry> visible) async {
    final account = _account;
    if (!available || account == null) return;
    try {
      final result = await _store.command(account, 'ack', {
        'entries': visible
            .map((e) => {'key': e.key, 'metAt': e.metAt.millisecondsSinceEpoch})
            .toList(),
      });
      if (!_disposed && owner.session?.accountId == account) {
        _apply(result);
        notifyListeners();
      }
    } catch (_) {
      /* A failed acknowledgement leaves the badge intact. */
    }
  }

  bool canUse(EncounterEntry entry) =>
      available &&
      entries.any((e) => e.key == entry.key && e.metAt == entry.metAt);
  Future<MemberProfile?> loadProfile(EncounterEntry entry) async {
    final session = owner.session;
    if (!canUse(entry) || session == null) return null;
    final id = entry.memberId;
    if (id == null) return entry.profile;
    try {
      // A fresh grant-protected projection also respects removed members/fields.
      final result = await api.members(session.token, entry.chapterId);
      if (!canUse(entry) ||
          owner.session?.token != session.token ||
          result.accountId != session.accountId) {
        return null;
      }
      final profile = result.members.members
          .where((p) => p.id == id)
          .firstOrNull;
      final state = await _store.command(
        session.accountId,
        profile == null ? 'forgetProfile' : 'profile',
        {
          'key': entry.key,
          if (profile != null) 'profile': _publicFields(profile),
        },
      );
      if (!_disposed && canUse(entry)) {
        _apply(state);
        notifyListeners();
        return profile;
      }
    } on ProfileException catch (error) {
      if ({
        ProfileFailure.forbidden,
        ProfileFailure.expired,
      }.contains(error.failure)) {
        await directory.refresh();
        return null;
      }
      if (error.failure == ProfileFailure.network && canUse(entry)) {
        return entry.profile;
      }
    } catch (_) {
      /* Keep the summary, never infer contact fields. */
    }
    return null;
  }

  Future<Uint8List?> loadPhoto(
    EncounterEntry entry,
    MemberProfile member,
  ) async {
    if (!canUse(entry) || member.photoUrl == null) return null;
    final bytes = await _photos.load(member.photoUrl!);
    return canUse(entry) ? bytes : null;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    owner.removeListener(_changed);
    directory.removeListener(_changed);
    nearby.removeListener(_nearbyChanged);
    super.dispose();
  }
}

Map<String, dynamic> _publicFields(MemberProfile profile) =>
    {...profile.toJson()}
      ..remove('latitude')
      ..remove('longitude');
