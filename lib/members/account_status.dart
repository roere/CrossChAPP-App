import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'member_sync.dart';

/// Stable data identifiers keep a saved selection independent of its wording.
class AccountStatusOption {
  const AccountStatusOption(this.id, this.labelKey, this.icon);

  final String id;
  final String labelKey;
  final String icon;
}

/// The UI can use a future AppBase source without changing local selections.
abstract interface class AccountStatusSource {
  Future<List<AccountStatusOption>> load();
}

class LocalAccountStatusSource implements AccountStatusSource {
  const LocalAccountStatusSource();

  static const options = [
    AccountStatusOption(
      'available',
      'crosschapp.account.status.available',
      'available',
    ),
    AccountStatusOption('coffee', 'crosschapp.account.status.coffee', 'coffee'),
    AccountStatusOption(
      'one_to_one',
      'crosschapp.account.status.one_to_one',
      'one_to_one',
    ),
    AccountStatusOption('later', 'crosschapp.account.status.later', 'later'),
  ];

  @override
  Future<List<AccountStatusOption>> load() async => options;
}

abstract interface class AccountStatusStore {
  Future<String?> read(String accountId);
  Future<void> save(String accountId, String statusId);
}

/// Account-scoped preferences on Android and iOS; no session credentials.
class FileAccountStatusStore implements AccountStatusStore {
  FileAccountStatusStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  static final _statusId = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
  static Future<void> _writes = Future.value();

  Future<File> _file(String accountId) async {
    if (!validAccountId(accountId)) throw ArgumentError.value(accountId);
    final directory = await _directory();
    return File('${directory.path}/crosschapp-account-status/$accountId.json');
  }

  @override
  Future<String?> read(String accountId) async {
    await _writes;
    final file = await _file(accountId);
    if (!await file.exists() || await file.length() > 4096) return null;
    try {
      final value = jsonDecode(await file.readAsString());
      if (value is! Map ||
          value['schema_version'] != 1 ||
          value['account_id'] != accountId ||
          value['status_id'] is! String ||
          !_statusId.hasMatch(value['status_id'] as String)) {
        return null;
      }
      return value['status_id'] as String;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> save(String accountId, String statusId) {
    if (!validAccountId(accountId)) throw ArgumentError.value(accountId);
    if (!_statusId.hasMatch(statusId)) throw ArgumentError.value(statusId);
    final task = _writes.then((_) async {
      final file = await _file(accountId);
      await file.parent.create(recursive: true);
      final pending = File('${file.path}.pending');
      try {
        await pending.writeAsString(
          jsonEncode({
            'schema_version': 1,
            'account_id': accountId,
            'status_id': statusId,
          }),
          flush: true,
        );
        await pending.rename(file.path);
      } finally {
        if (await pending.exists()) await pending.delete();
      }
    });
    _writes = task.catchError((Object _) {});
    return task;
  }
}
