import 'package:flutter/services.dart';

abstract interface class MemberStore {
  Future<String?> read();
  Future<void> write(String value, List<String> photoKeys);
  Future<void> clear();
  Future<Uint8List?> readPhoto(String key);
  Future<void> writePhoto(String key, Uint8List bytes);
}

/// Native AES-GCM/Android Keystore vault in noBackupFilesDir.
class AndroidMemberStore implements MemberStore {
  static const channel = MethodChannel('de.koenigsforst.bni_app/members');
  @override
  Future<String?> read() => channel.invokeMethod<String>('read');
  @override
  Future<void> write(String value, List<String> photoKeys) => channel
      .invokeMethod<void>('write', {'value': value, 'photoKeys': photoKeys});
  @override
  Future<void> clear() => channel.invokeMethod<void>('clear');
  @override
  Future<Uint8List?> readPhoto(String key) =>
      channel.invokeMethod<Uint8List>('readPhoto', {'key': key});
  @override
  Future<void> writePhoto(String key, Uint8List bytes) =>
      channel.invokeMethod<void>('writePhoto', {'key': key, 'bytes': bytes});
}

/// Isolated storage for tests and explicitly injected non-native clients.
class MemoryMemberStore implements MemberStore {
  String? value;
  Set<String> _keys = {};
  final Map<String, Uint8List> photos = {};
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value, List<String> photoKeys) async {
    this.value = value;
    _keys = photoKeys.toSet();
    photos.removeWhere((key, _) => !_keys.contains(key));
  }

  @override
  Future<void> clear() async {
    value = null;
    photos.clear();
    _keys = {};
  }

  @override
  Future<Uint8List?> readPhoto(String key) async =>
      _keys.contains(key) ? photos[key] : null;
  @override
  Future<void> writePhoto(String key, Uint8List bytes) async {
    if (_keys.contains(key)) photos[key] = Uint8List.fromList(bytes);
  }
}
