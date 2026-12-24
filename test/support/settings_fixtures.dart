import 'package:bni_app/settings/app_settings.dart';

class MemorySettings implements AppSettingsStore {
  String address = defaultDownloadAddress;
  int saves = 0;
  bool failSave = false;

  @override
  Future<String> loadDownloadAddress() async => address;

  @override
  Future<void> saveDownloadAddress(String value) async {
    if (failSave) throw Exception('storage unavailable');
    saves++;
    address = value;
  }
}
