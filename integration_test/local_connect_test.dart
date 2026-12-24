import 'package:bni_app/local_connect/local_bluetooth.dart';
import 'package:bni_app/updates/installed_release.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Native installed identity reports the actual package version', (
    tester,
  ) async {
    final value = await AndroidInstalledRelease().version();
    expect(value, isNotNull);
    expect(value!.name, '0.1.14');
    expect(value.code, 15);
  });
  testWidgets(
    'Framework Bluetooth channel reports capability and stops without radio start or credentials',
    (tester) async {
      final radio = AndroidLocalBluetooth();
      final events = <Map<Object?, Object?>>[];
      final stream = radio.events.listen(events.add);
      final status = await radio.status();
      expect({
        'ready',
        'unsupported',
        'permission',
        'bluetooth_off',
        'location_off',
      }, contains(status));
      await radio.stop();
      await tester.pump(const Duration(milliseconds: 300));
      expect(events.where((e) => e['type'] == 'state').last['active'], isFalse);
      expect(events.where((e) => e['type'] == 'card'), isEmpty);
      await stream.cancel();
    },
  );
}
