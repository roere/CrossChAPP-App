import 'dart:convert';

import 'package:flutter/services.dart';

import 'appbase_api.dart';

class SavedLogin {
  const SavedLogin(this.identifier, this.password);
  final String identifier;
  final String password;
}

abstract interface class LoginStore {
  Future<SavedLogin?> read();
  Future<void> save(SavedLogin login);
  Future<void> clear();
}

/// Optional credentials have their own Keystore key, separate from member data.
class AndroidLoginStore implements LoginStore {
  static const _channel = MethodChannel('de.koenigsforst.bni_app/members');

  @override
  Future<SavedLogin?> read() async {
    final raw = await _channel.invokeMethod<String>('readLogin');
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final identifier = json['identifier'];
      final password = json['password'];
      if (json['version'] != 1 ||
          json['server'] != 'https://${AppBaseProfileApi.host}' ||
          identifier is! String ||
          identifier.trim().isEmpty ||
          password is! String ||
          password.isEmpty) {
        throw const FormatException('invalid_saved_login');
      }
      return SavedLogin(identifier, password);
    } on FormatException {
      await clear();
      return null;
    } on TypeError {
      await clear();
      return null;
    }
  }

  @override
  Future<void> save(SavedLogin login) =>
      _channel.invokeMethod<void>('writeLogin', {
        'value': jsonEncode({
          'version': 1,
          'server': 'https://${AppBaseProfileApi.host}',
          'identifier': login.identifier,
          'password': login.password,
        }),
      });

  @override
  Future<void> clear() => _channel.invokeMethod<void>('clearLogin');
}

class MemoryLoginStore implements LoginStore {
  SavedLogin? value;
  @override
  Future<SavedLogin?> read() async => value;
  @override
  Future<void> save(SavedLogin login) async => value = login;
  @override
  Future<void> clear() async => value = null;
}
