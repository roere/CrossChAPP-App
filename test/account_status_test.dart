import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/account_status.dart';
import 'package:bni_app/members/account_status_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class StatusStore implements AccountStatusStore {
  final values = <String, String>{};
  final pendingReads = <String, Completer<String?>>{};
  Completer<void>? pendingSave;
  bool failSave = false;

  @override
  Future<String?> read(String accountId) async =>
      pendingReads[accountId]?.future ?? values[accountId];

  @override
  Future<void> save(String accountId, String statusId) async {
    if (failSave) throw const FileSystemException('fixture');
    await pendingSave?.future;
    values[accountId] = statusId;
  }
}

class StatusSource implements AccountStatusSource {
  StatusSource(this.options);
  final List<AccountStatusOption> options;

  @override
  Future<List<AccountStatusOption>> load() async => options;
}

Widget statusApp(
  StatusStore store, {
  String account = '1001',
  Locale locale = const Locale('de'),
  AccountStatusSource source = const LocalAccountStatusSource(),
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(24),
      child: AccountStatusSelector(
        accountId: account,
        source: source,
        store: store,
      ),
    ),
  ),
);

String? selected(WidgetTester tester) => tester
    .widget<DropdownButton<String>>(
      find.byKey(const ValueKey('accountStatusDropdown')),
    )
    .value;

Future<void> choose(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('accountStatusDropdown')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  group('Local status persistence', () {
    late Directory directory;
    late FileAccountStatusStore store;
    setUp(() {
      directory = Directory.systemTemp.createTempSync('crosschapp-status-');
      store = FileAccountStatusStore(directory: () async => directory);
    });
    tearDown(() => directory.deleteSync(recursive: true));

    test(
      'Selections survive a new store and remain isolated by account',
      () async {
        await store.save('1001', 'coffee');
        await store.save('1002', 'later');
        final restored = FileAccountStatusStore(
          directory: () async => directory,
        );
        expect(await restored.read('1001'), 'coffee');
        expect(await restored.read('1002'), 'later');
        expect(await restored.read('1003'), isNull);
        expect(directory.listSync(recursive: true).whereType<File>().length, 2);
      },
    );

    test(
      'Concurrent selections commit in order without losing another account',
      () async {
        await Future.wait([
          store.save('1001', 'coffee'),
          store.save('1002', 'later'),
          store.save('1001', 'one_to_one'),
        ]);
        expect(await store.read('1001'), 'one_to_one');
        expect(await store.read('1002'), 'later');
      },
    );

    test('Corrupt or foreign-owner records cannot supply a status', () async {
      await store.save('1001', 'coffee');
      final file = File(
        '${directory.path}/crosschapp-account-status/1001.json',
      );
      for (final raw in [
        '{"schema_version":',
        jsonEncode({
          'schema_version': 1,
          'account_id': '1002',
          'status_id': 'later',
        }),
        jsonEncode({
          'schema_version': 2,
          'account_id': '1001',
          'status_id': 'later',
        }),
      ]) {
        await file.writeAsString(raw);
        expect(await store.read('1001'), isNull);
      }
      expect(() => store.save('../1002', 'coffee'), throwsArgumentError);
      expect(() => store.save('1001', '../later'), throwsArgumentError);
    });

    test(
      'A failed write preserves the saved selection and permits a retry',
      () async {
        await store.save('1001', 'coffee');
        final broken = FileAccountStatusStore(
          directory: () async => throw const FileSystemException('fixture'),
        );
        await expectLater(
          broken.save('1001', 'later'),
          throwsA(isA<FileSystemException>()),
        );
        expect(await store.read('1001'), 'coffee');
        await store.save('1001', 'later');
        expect(await store.read('1001'), 'later');
      },
    );
  });

  testWidgets('A selected ID survives reopening and a language change', (
    tester,
  ) async {
    final store = StatusStore()..values['1001'] = 'coffee';
    await tester.pumpWidget(statusApp(store));
    await tester.pumpAndSettle();
    expect(selected(tester), 'coffee');
    await choose(tester, 'Kontaktier mich gerne später');
    expect(store.values['1001'], 'later');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(statusApp(store, locale: const Locale('en')));
    await tester.pumpAndSettle();
    expect(selected(tester), 'later');
    expect(find.text('Feel free to contact me later'), findsOneWidget);
  });

  testWidgets(
    'An unsuccessful save retains the old choice and reports the failure',
    (tester) async {
      final store = StatusStore()
        ..values['1001'] = 'coffee'
        ..failSave = true;
      await tester.pumpWidget(statusApp(store));
      await tester.pumpAndSettle();
      await choose(tester, 'Zeit für ein 1-2-1');
      expect(selected(tester), 'coffee');
      expect(store.values['1001'], 'coffee');
      expect(find.textContaining('nicht lokal gespeichert'), findsOneWidget);
      store.failSave = false;
      await choose(tester, 'Zeit für ein 1-2-1');
      expect(selected(tester), 'one_to_one');
      expect(store.values['1001'], 'one_to_one');
    },
  );

  testWidgets('A delayed restore cannot overwrite a different account', (
    tester,
  ) async {
    final pending = Completer<String?>();
    final store = StatusStore()
      ..pendingReads['1001'] = pending
      ..values['1002'] = 'later';
    await tester.pumpWidget(statusApp(store));
    await tester.pumpAndSettle();
    await tester.pumpWidget(statusApp(store, account: '1002'));
    await tester.pumpAndSettle();
    expect(selected(tester), 'later');
    pending.complete('coffee');
    await tester.pumpAndSettle();
    expect(selected(tester), 'later');
    expect(tester.takeException(), isNull);
  });

  testWidgets('A pending save remains bound to its original account', (
    tester,
  ) async {
    final pending = Completer<void>();
    final store = StatusStore()
      ..pendingSave = pending
      ..values['1002'] = 'later';
    await tester.pumpWidget(statusApp(store));
    await tester.pumpAndSettle();
    await choose(tester, 'Zeit für einen Kaffee');
    await tester.pumpWidget(statusApp(store, account: '1002'));
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    expect(selected(tester), 'later');
    expect(store.values['1001'], 'coffee');
    expect(store.values['1002'], 'later');
  });

  testWidgets(
    'An injected option source supports new IDs and long labels on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = StatusStore()..values['1001'] = 'future_later';
      final source = StatusSource([
        LocalAccountStatusSource.options.first,
        const AccountStatusOption(
          'future_later',
          'crosschapp.account.status.later',
          'later',
        ),
      ]);
      await tester.pumpWidget(statusApp(store, source: source));
      await tester.pumpAndSettle();
      expect(selected(tester), 'future_later');
      await choose(tester, 'Verfügbar');
      expect(store.values['1001'], 'available');
      expect(tester.takeException(), isNull);
    },
  );
}
