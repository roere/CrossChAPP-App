import 'package:flutter/services.dart';

const defaultDownloadAddress = String.fromEnvironment(
  'BNI_UPDATE_SHARE_URL',
  defaultValue: 'https://cloud.roederstein.de/index.php/s/HCCHpyrrJRDHKYN',
);

abstract interface class AppSettingsStore {
  Future<String> loadDownloadAddress();
  Future<void> saveDownloadAddress(String address);
}

class AndroidAppSettings implements AppSettingsStore {
  static const _channel = MethodChannel('de.koenigsforst.bni_app/updates');

  @override
  Future<String> loadDownloadAddress() async =>
      await _channel.invokeMethod<String>('loadDownloadAddress', {
        'defaultAddress': defaultDownloadAddress,
      }) ??
      defaultDownloadAddress;

  @override
  Future<void> saveDownloadAddress(String address) => _channel
      .invokeMethod<void>('saveDownloadAddress', {'address': address.trim()});
}
