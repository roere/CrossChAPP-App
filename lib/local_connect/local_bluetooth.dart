import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../members/appbase_api.dart';
import '../members/members_controller.dart';
import 'local_card.dart';
import 'self_profile.dart';

abstract interface class LocalBluetoothService {
  Stream<Map<Object?, Object?>> get events;
  Future<String> status();
  Future<void> start(LocalCard card);
  Future<void> connect(String id);
  Future<void> approve();
  Future<void> stop();
  Future<void> settings();
}

class AndroidLocalBluetooth implements LocalBluetoothService {
  static const _methods = MethodChannel(
    'de.koenigsforst.bni_app/local_bluetooth',
  );
  static const _events = EventChannel(
    'de.koenigsforst.bni_app/local_bluetooth_events',
  );
  @override
  Stream<Map<Object?, Object?>> get events => _events
      .receiveBroadcastStream()
      .map((e) => Map<Object?, Object?>.from(e as Map));
  @override
  Future<String> status() async =>
      await _methods.invokeMethod<String>('status') ?? 'unsupported';
  @override
  Future<void> start(LocalCard card) =>
      _methods.invokeMethod('start', {'card': card.encode()});
  @override
  Future<void> connect(String id) =>
      _methods.invokeMethod('connect', {'id': id});
  @override
  Future<void> approve() => _methods.invokeMethod('approve');
  @override
  Future<void> stop() => _methods.invokeMethod('stop');
  @override
  Future<void> settings() => _methods.invokeMethod('settings');
}

class LocalConnectController extends ChangeNotifier {
  LocalConnectController(this.service, this.profiles, this.members) {
    _token = members.session?.token;
    _profileRevision = members.selfProfileRevision;
    members.addListener(_accountChanged);
    _subscription = service.events.listen(
      _event,
      onError: (Object _) {
        unawaited(stop(error: 'connection_failed'));
      },
    );
  }
  final LocalBluetoothService service;
  final SelfProfileApi profiles;
  final MembersController members;
  late final StreamSubscription<Map<Object?, Object?>> _subscription;
  bool active = false, loading = false, commandBusy = false;
  String state = 'idle';
  String? error;
  ProfileFailure? profileError;
  SelfProfile? profile;
  List<String> peers = const [];
  final List<LocalCard> received = [];
  final fields = <String, bool>{
    'company': false,
    'phone': false,
    'email': false,
    'website': false,
  };
  String? _token;
  int _profileRevision = 0;
  int _generation = 0;
  bool _disposed = false, _acceptEvents = false;
  bool get authenticated => members.authenticated;
  LocalCard? get selected => profile?.card.select(
    company: fields['company']!,
    phone: fields['phone']!,
    email: fields['email']!,
    website: fields['website']!,
  );
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> inspect() async {
    try {
      final status = await service.status();
      if (!_disposed && status != 'ready' && status != 'permission') {
        error = status;
        _notify();
      }
    } catch (_) {
      if (!_disposed) {
        error = 'unsupported';
        _notify();
      }
    }
  }

  void _accountChanged() {
    if (_token == members.session?.token &&
        _profileRevision == members.selfProfileRevision) {
      return;
    }
    _token = members.session?.token;
    _profileRevision = members.selfProfileRevision;
    _generation++;
    loading = false;
    profile = null;
    profileError = null;
    received.clear();
    fields.updateAll((_, _) => false);
    unawaited(stop());
    const blocked = {
      ProfileFailure.forbidden,
      ProfileFailure.chapterSelection,
      ProfileFailure.resetRequired,
    };
    if (authenticated && !blocked.contains(members.error)) {
      unawaited(loadProfile());
    } else if (blocked.contains(members.error)) {
      profileError = members.error;
    }
  }

  Future<void> loadProfile({bool refresh = false}) async {
    if (loading || active || members.session == null) return;
    final session = members.session!, generation = ++_generation;
    final revision = members.selfProfileRevision;
    loading = true;
    profile = null;
    profileError = null;
    _notify();
    try {
      final cached = members.selfProfile;
      final value = !refresh && cached != null
          ? cached
          : await profiles.read(session);
      if (_disposed || generation != _generation || _token != session.token) {
        return;
      }
      if (value.accountId != session.accountId) {
        throw const ProfileException(ProfileFailure.invalidResponse);
      }
      value.card.encode();
      if (members.selfProfileRevision != revision) return;
      if (!identical(value, cached) &&
          !await members.rememberSelfProfile(session, value, revision)) {
        return;
      }
      if (_disposed || generation != _generation || _token != session.token) {
        return;
      }
      profile = value;
      fields.updateAll((_, _) => false);
    } on ProfileException catch (e) {
      if (!_disposed && generation == _generation) {
        profileError = e.failure;
        if (e.failure == ProfileFailure.expired ||
            e.failure == ProfileFailure.forbidden) {
          await members.rejectSession(e.failure);
        } else if (e.failure == ProfileFailure.chapterSelection) {
          await members.discardSelfProfile(failure: e.failure);
        }
      }
    } catch (_) {
      if (!_disposed && generation == _generation) {
        profileError = ProfileFailure.invalidResponse;
      }
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        _notify();
      }
    }
  }

  void select(String field, bool value) {
    if (!active && fields.containsKey(field)) {
      fields[field] = value;
      _notify();
    }
  }

  Future<void> start() async {
    if (_disposed || active || commandBusy || loading || !authenticated) {
      return;
    }
    if (profile == null) {
      final pending = loadProfile(), generation = _generation;
      await pending;
      if (_generation != generation) return;
    }
    if (_disposed ||
        active ||
        commandBusy ||
        !authenticated ||
        selected == null) {
      return;
    }
    error = null;
    state = 'starting';
    active = true;
    _acceptEvents = true;
    _notify();
    await _command(() => service.start(selected!));
  }

  Future<void> connect(String id) async {
    if (active && peers.contains(id) && state == 'searching') {
      await _command(() => service.connect(id));
    }
  }

  Future<void> approve() async {
    if (active && state == 'approval') await _command(service.approve);
  }

  Future<void> settings() async {
    await stop();
    await _command(service.settings);
  }

  Future<void> _command(Future<void> Function() action) async {
    if (commandBusy || _disposed) return;
    commandBusy = true;
    _notify();
    try {
      await action();
    } on PlatformException catch (e) {
      await stop(error: e.code);
    } catch (_) {
      await stop(error: 'connection_failed');
    } finally {
      commandBusy = false;
      _notify();
    }
  }

  Future<void> stop({String? error}) async {
    _acceptEvents = false;
    active = false;
    peers = const [];
    state = 'idle';
    this.error = error;
    _notify();
    try {
      await service.stop();
    } catch (_) {
      /* Native onStop/process teardown is also enforced. */
    }
  }

  void background() {
    _generation++;
    loading = false;
    unawaited(stop());
  }

  void _event(Map<Object?, Object?> event) {
    if (_disposed || !_acceptEvents) return;
    switch (event['type']) {
      case 'state':
        final next = event['state'];
        if (next is! String ||
            !const {
              'idle',
              'starting',
              'searching',
              'connecting',
              'pairing',
              'approval',
              'waiting',
              'complete',
              'error',
            }.contains(next)) {
          return;
        }
        state = next;
        active = event['active'] == true;
        error = event['error'] is String ? event['error'] as String : null;
        if (!active) _acceptEvents = false;
      case 'peers':
        final rows = event['peers'];
        if (rows is! List || rows.length > 24) {
          unawaited(stop(error: 'protocol_failed'));
          return;
        }
        peers = rows
            .map((row) => row is Map ? row['id'] : null)
            .whereType<String>()
            .where((id) => RegExp(r'^[a-f0-9-]{36}$').hasMatch(id))
            .toList(growable: false);
      case 'card':
        final bytes = event['card'];
        try {
          if (bytes is! Uint8List || !active) {
            throw const FormatException('invalid_card');
          }
          final card = LocalCard.decode(bytes);
          if (received.length < 10) received.add(card);
        } catch (_) {
          unawaited(stop(error: 'protocol_failed'));
          return;
        }
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _acceptEvents = false;
    members.removeListener(_accountChanged);
    unawaited(_subscription.cancel());
    unawaited(service.stop().catchError((Object _) {}));
    profile = null;
    received.clear();
    super.dispose();
  }
}
