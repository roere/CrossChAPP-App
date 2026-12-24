import 'package:flutter/services.dart';

class InstalledVersion {
  const InstalledVersion(this.name, this.code);
  final String name;
  final int code;
}

abstract interface class InstalledReleaseService {
  Future<InstalledVersion?> version();
  Future<DateTime?> publication(String address);
}

class AndroidInstalledRelease implements InstalledReleaseService {
  static const _channel = MethodChannel('de.koenigsforst.bni_app/updates');
  @override
  Future<InstalledVersion?> version() async {
    final value = await _channel.invokeMapMethod<String, dynamic>(
      'installedVersion',
    );
    if (value == null ||
        value['versionName'] is! String ||
        value['versionCode'] is! int) {
      return null;
    }
    return InstalledVersion(
      value['versionName'] as String,
      value['versionCode'] as int,
    );
  }

  @override
  Future<DateTime?> publication(String address) async {
    final value = await _channel.invokeMethod<String>('installedPublication', {
      'address': address,
    });
    return value == null ? null : DateTime.tryParse(value)?.toLocal();
  }
}
