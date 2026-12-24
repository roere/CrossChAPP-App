import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../settings/app_settings.dart';
import '../distribution.dart';

/// A cloud folder or APK address selected in the local admin menu.
class UpdateFeed {
  UpdateFeed.fromAddress(String address) {
    final uri = Uri.parse(address.trim());
    final share = RegExp(r'^/(?:index\.php/)?s/([A-Za-z0-9]{10,})/?$')
        .firstMatch(uri.path);
    final dav = RegExp(
      r'^/public\.php/dav/files/([A-Za-z0-9]{10,})/(?:[A-Za-z0-9][A-Za-z0-9._-]*\.apk)?$',
    ).firstMatch(uri.path);
    if (uri.scheme != 'https' ||
        uri.host != 'cloud.roederstein.de' ||
        uri.hasPort && uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        address.contains('..') ||
        address.contains('%') ||
        share == null && dav == null) {
      throw const FormatException(
        'Expected a Röderstein Cloud folder or APK address',
      );
    }
    manifest = Uri.https(
      uri.host,
      '/public.php/dav/files/${(share ?? dav)!.group(1)}/bni-app-update.json',
    );
  }

  late final Uri manifest;
}

class AvailableUpdate {
  const AvailableUpdate({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
  });

  factory AvailableUpdate.fromMap(Map<Object?, Object?> map, UpdateFeed feed) {
    final code = map['versionCode'];
    final version = map['versionName'];
    final url = map['apkUrl'];
    if (code is! int ||
        code <= 0 ||
        code > 2100000000 ||
        version is! String ||
        url is! String ||
        version.length > 64 ||
        !RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?$')
            .hasMatch(version) ||
        version.contains('..')) {
      throw const FormatException('Invalid update response');
    }
    final uri = Uri.parse(url);
    final expected = feed.manifest.resolve('BNI-App-$version-build$code.apk');
    if (uri != expected || uri.scheme != 'https') {
      throw const FormatException('Unexpected APK location');
    }
    return AvailableUpdate(
      versionCode: code,
      versionName: version,
      apkUrl: uri,
    );
  }

  final int versionCode;
  final String versionName;
  final Uri apkUrl;
}

abstract interface class AppUpdateService {
  Future<AvailableUpdate?> check({bool force = false});
  Future<void> dismiss(AvailableUpdate update);
  Future<bool> open(AvailableUpdate update);
}

class AndroidAppUpdates implements AppUpdateService {
  AndroidAppUpdates({this.shareUrl, AppSettingsStore? settings})
    : _settings = settings ?? AndroidAppSettings();

  static const _channel = MethodChannel('de.koenigsforst.bni_app/updates');
  final String? shareUrl;
  final AppSettingsStore _settings;
  String? _configuredAddress;

  @override
  Future<AvailableUpdate?> check({bool force = false}) async {
    if (isFdroidBuild) return null;
    if (defaultTargetPlatform != TargetPlatform.android) {
      if (force) throw UnsupportedError('Android update service unavailable');
      return null;
    }
    try {
      final address = shareUrl ?? await _settings.loadDownloadAddress();
      final feed = UpdateFeed.fromAddress(address);
      if (_configuredAddress != address) {
        await _channel.invokeMethod<void>('configure', {
          'feedUrl': feed.manifest.toString(),
        });
        _configuredAddress = address;
      }
      final result = await _channel.invokeMapMethod<Object?, Object?>('check', {
        'force': force,
      });
      return result == null ? null : AvailableUpdate.fromMap(result, feed);
    } on PlatformException {
      _configuredAddress = null;
      if (force) rethrow;
      return null;
    } on MissingPluginException {
      _configuredAddress = null;
      if (force) rethrow;
      return null;
    } on FormatException {
      if (force) rethrow;
      return null;
    }
  }

  @override
  Future<void> dismiss(AvailableUpdate update) async {
    if (isFdroidBuild) return;
    await _channel.invokeMethod<void>('dismiss', {
      'versionCode': update.versionCode,
    });
  }

  @override
  Future<bool> open(AvailableUpdate update) async =>
      !isFdroidBuild &&
      (await _channel.invokeMethod<bool>('openUpdate', {
            'versionCode': update.versionCode,
          }) ??
          false);
}
