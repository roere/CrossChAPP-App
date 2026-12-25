import 'dart:async';

import 'package:flutter/services.dart';

import 'account_status.dart';
import 'account_status_api.dart';
import 'appbase_api.dart';

/// Local saves remain usable offline. Retry the latest value on resume/poll;
/// asynchronous work always retains its original account and session token.
class AccountStatusSync implements AccountStatusStore {
  AccountStatusSync({
    AccountStatusStore? local,
    AccountStatusApi? api,
    Future<void> Function(AppBaseSession, String)? publishLocal,
  }) : _local = local ?? FileAccountStatusStore(),
       _api = api ?? HttpAccountStatusApi(),
       _publishLocal = publishLocal ?? _native;
  final AccountStatusStore _local;
  final AccountStatusApi _api;
  final Future<void> Function(AppBaseSession, String) _publishLocal;
  AppBaseSession? _session;
  Future<void>? _pending;
  Timer? _timer;
  int _revision = 0;
  bool _disposed = false;

  static Future<void> _native(AppBaseSession owner, String value) async {
    try {
      await const MethodChannel('de.koenigsforst.bni_app/member_search')
          .invokeMethod<void>('availability', {
            'accountId': owner.accountId,
            'statusId': value,
          });
    } on MissingPluginException {
      // iOS currently uses the common HTTPS status path.
    }
  }

  void updateSession(AppBaseSession? session) {
    if (_disposed ||
        (_session?.token == session?.token &&
            _session?.accountId == session?.accountId)) {
      return;
    }
    _session = session;
    _revision++;
    _timer?.cancel();
    if (session != null) {
      _timer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(sync()),
      );
      unawaited(sync());
    }
  }

  bool _current(AppBaseSession owner) =>
      !_disposed &&
      _session?.token == owner.token &&
      _session?.accountId == owner.accountId;

  @override
  Future<String?> read(String accountId) async {
    if (_session?.accountId == accountId) await sync();
    return _local.read(accountId);
  }

  @override
  Future<void> save(String accountId, String statusId) async {
    await _local.save(accountId, statusId);
    _revision++;
    if (_session?.accountId == accountId) unawaited(sync());
  }

  Future<void> sync() {
    if (_disposed || _session == null) return Future.value();
    if (_pending != null) return _pending!;
    final task = _sync();
    _pending = task;
    return task.whenComplete(() {
      if (identical(_pending, task)) _pending = null;
    });
  }

  Future<void> _sync() async {
    final owner = _session!;
    var revision = _revision;
    try {
      var value = await _local.read(owner.accountId);
      if (!_current(owner)) return;
      if (value == null) {
        // Restore a previous server choice on a new installation if reachable.
        try {
          value = await _api.read(owner);
        } catch (_) {}
        if (!_current(owner)) return;
        if (_revision != revision) {
          value = await _local.read(owner.accountId);
        }
        value ??= LocalAccountStatusSource.options.first.id;
        await _local.save(owner.accountId, value);
      }
      while (_current(owner)) {
        revision = _revision;
        value = await _local.read(owner.accountId) ?? value!;
        if (!_current(owner)) return;
        try {
          await _publishLocal(owner, value);
        } catch (_) {}
        if (!_current(owner)) return;
        try {
          await _api.save(owner, value);
        } catch (_) {}
        if (_revision == revision) return;
      }
    } catch (_) {
      // Preserve the local preference; resume and the bounded poll retry it.
    } finally {
      if (!_disposed && _session != null && !_current(owner)) {
        scheduleMicrotask(() {
          _pending = null;
          unawaited(sync());
        });
      }
    }
  }

  void dispose() {
    _disposed = true;
    _session = null;
    _timer?.cancel();
  }
}
