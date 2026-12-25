import 'dart:async';
import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/account_status_api.dart';
import 'package:bni_app/members/account_status.dart';
import 'package:bni_app/members/account_status_sync.dart';
import 'package:bni_app/members/appbase_api.dart';
import 'package:bni_app/members/member_status.dart';
import 'package:bni_app/network/personal_json.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'account_status_test.dart' show StatusStore;

class RemoteStatus implements AccountStatusApi {
  String? restored;
  bool offline = false;
  final writes = <(String, String)>[];
  Completer<void>? blocked;
  @override
  Future<String?> read(AppBaseSession session) async => restored;
  @override
  Future<void> save(AppBaseSession session, String value) async {
    await blocked?.future;
    if (offline) throw StateError('offline');
    writes.add((session.accountId, value));
  }

  @override
  Future<String?> profile(AppBaseSession session, String memberId) async =>
      restored;
}

const owner = AppBaseSession('fixture-token', 'Fixture', accountId: '1001');

class ConfiguredStatusSource implements AccountStatusSource {
  @override
  Future<List<AccountStatusOption>> load() async => [
    AccountStatusOption.fromMap({
      'id': 'available',
      'label_key': 'crosschapp.account.status.available',
      'icon': 'available',
      'highlight': 'red',
    }),
  ];
}

void main() {
  test(
    'Status color mapping round trips through the future AppBase contract',
    () {
      for (final option in LocalAccountStatusSource.options) {
        expect(
          AccountStatusOption.fromMap(option.toMap()).toMap(),
          option.toMap(),
        );
      }
      expect(LocalAccountStatusSource.options.map((o) => o.highlight), [
        AccountStatusHighlight.green,
        AccountStatusHighlight.transparent,
        AccountStatusHighlight.transparent,
        AccountStatusHighlight.red,
      ]);
      final old = {
        'id': 'coffee',
        'label_key': 'crosschapp.account.status.coffee',
        'icon': 'coffee',
      };
      expect(
        AccountStatusOption.fromMap(old).highlight,
        AccountStatusHighlight.transparent,
      );
      expect(
        AccountStatusOption.fromMap({...old, 'highlight': 'unknown'}).highlight,
        AccountStatusHighlight.transparent,
      );
      expect(
        () => AccountStatusOption.fromMap({...old, 'id': '../invalid'}),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'Status badges use the configured green, red or existing neutral background',
    (tester) async {
      Widget app(
        String value, {
        AccountStatusSource source = const LocalAccountStatusSource(),
      }) => MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: MemberStatus(memberId: 'fixture', value: value, source: source),
        ),
      );
      Color color() =>
          (tester
                      .widget<Container>(
                        find.byKey(const ValueKey('memberStatus')),
                      )
                      .decoration
                  as BoxDecoration)
              .color!;
      await tester.pumpWidget(app('available'));
      await tester.pumpAndSettle();
      expect(color(), const Color(0xFF087F5B).withValues(alpha: .14));
      await tester.pumpWidget(app('later'));
      await tester.pumpAndSettle();
      final red = color();
      expect(red, const Color(0xFFCF1633).withValues(alpha: .12));
      await tester.pumpWidget(app('coffee'));
      await tester.pumpAndSettle();
      final neutral = color();
      expect(
        neutral,
        Theme.of(tester.element(find.byType(MemberStatus)))
            .colorScheme
            .surfaceContainerHighest
            .withValues(alpha: .65),
      );
      await tester.pumpWidget(app('one_to_one'));
      await tester.pumpAndSettle();
      expect(color(), neutral);
      await tester.pumpWidget(
        app('available', source: ConfiguredStatusSource()),
      );
      await tester.pumpAndSettle();
      expect(
        color(),
        red,
        reason: 'Presentation follows source metadata, not hardcoded IDs',
      );
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
      expect(find.text('Verfügbar'), findsOneWidget);
    },
  );
  test(
    'Offline selection publishes locally and retries only the latest value',
    () async {
      final local = StatusStore()..values['1001'] = 'available';
      final remote = RemoteStatus()..offline = true;
      final native = <(String, String)>[];
      final sync = AccountStatusSync(
        local: local,
        api: remote,
        publishLocal: (s, v) async {
          native.add((s.accountId, v));
        },
      );
      addTearDown(sync.dispose);
      sync.updateSession(owner);
      await sync.sync();
      await sync.save('1001', 'coffee');
      await sync.sync();
      expect(await local.read('1001'), 'coffee');
      expect(native.last, ('1001', 'coffee'));
      expect(remote.writes, isEmpty);
      remote.offline = false;
      await sync.sync();
      expect(remote.writes, [('1001', 'coffee')]);
    },
  );
  test(
    'Changing a selection during upload cannot leave the older server value',
    () async {
      final local = StatusStore()..values['1001'] = 'available';
      final remote = RemoteStatus()..blocked = Completer<void>();
      final sync = AccountStatusSync(
        local: local,
        api: remote,
        publishLocal: (s, v) async {},
      );
      addTearDown(sync.dispose);
      sync.updateSession(owner);
      await Future<void>.delayed(Duration.zero);
      await sync.save('1001', 'later');
      remote.blocked!.complete();
      await sync.sync();
      expect(remote.writes.last, ('1001', 'later'));
    },
  );
  test(
    'A delayed request retains its owner across account changes and logout',
    () async {
      final local = StatusStore()
        ..values.addAll({'1001': 'coffee', '1002': 'later'});
      final remote = RemoteStatus()..blocked = Completer<void>();
      final native = <(String, String)>[];
      final sync = AccountStatusSync(
        local: local,
        api: remote,
        publishLocal: (s, v) async {
          native.add((s.accountId, v));
        },
      );
      addTearDown(sync.dispose);
      sync.updateSession(owner);
      await Future<void>.delayed(Duration.zero);
      sync.updateSession(
        const AppBaseSession('second', 'Second', accountId: '1002'),
      );
      remote.blocked!.complete();
      await sync.sync();
      await Future<void>.delayed(Duration.zero);
      await sync.sync();
      expect(remote.writes.last, ('1002', 'later'));
      expect(remote.writes, isNot(contains(('1002', 'coffee'))));
      sync.updateSession(null);
      await sync.save('1001', 'one_to_one');
      await sync.sync();
      expect(native.last, ('1002', 'later'));
    },
  );
  test('A new installation restores the previous server choice', () async {
    final local = StatusStore(),
        remote = RemoteStatus()..restored = 'one_to_one';
    final sync = AccountStatusSync(
      local: local,
      api: remote,
      publishLocal: (s, v) async {},
    );
    addTearDown(sync.dispose);
    sync.updateSession(owner);
    expect(await sync.read('1001'), 'one_to_one');
  });
  test(
    'HTTP status uses personal authorization and checks owner and wire type',
    () async {
      var wrongOwner = false;
      final api = HttpAccountStatusApi(
        wire: PersonalJson(
          clientFactory: () => MockClient((request) async {
            expect(request.url.host, 'it.roederstein.de');
            expect(request.followRedirects, isFalse);
            expect(request.headers['Authorization'], 'Bearer fixture-token');
            if (request.method == 'PUT') {
              expect(jsonDecode(request.body), {'status_id': 'coffee'});
            }
            return http.Response(
              jsonEncode({
                'ok': true,
                'schema_version': 1,
                'generated_at': '2026-12-25T01:00:00.000000Z',
                'account_id': wrongOwner ? '1002' : '1001',
                'status_id': 'coffee',
              }),
              200,
              headers: {
                'content-type': 'application/json',
                'cache-control': 'private, no-store',
              },
            );
          }),
        ),
      );
      expect(await api.read(owner), 'coffee');
      await api.save(owner, 'coffee');
      wrongOwner = true;
      await expectLater(api.read(owner), throwsFormatException);
    },
  );
  testWidgets(
    'Other profiles show localized status and matching icon, legacy values stay absent',
    (tester) async {
      Widget app(String? value) => MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: MemberStatus(memberId: 'fixture', value: value),
        ),
      );
      await tester.pumpWidget(app('coffee'));
      await tester.pumpAndSettle();
      expect(find.text('Status:'), findsNothing);
      expect(find.text('Zeit für einen Kaffee'), findsOneWidget);
      expect(find.byIcon(Icons.local_cafe_outlined), findsOneWidget);
      final badge = tester.widget<Container>(
        find.byKey(const ValueKey('memberStatus')),
      );
      expect((badge.decoration! as BoxDecoration).color, isNotNull);
      await tester.pumpWidget(app(null));
      await tester.pumpAndSettle();
      expect(find.text('Status:'), findsNothing);
    },
  );
  testWidgets(
    'Status stays beside the name when it fits and wraps on narrow screens',
    (tester) async {
      Widget app(double width, double scale) => MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: const MemberStatus(
                  memberId: 'fixture',
                  value: 'later',
                  leading: Text('René Röderstein'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(700, 1));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('René Röderstein')).dy,
        closeTo(
          tester.getCenter(find.byKey(const ValueKey('memberStatus'))).dy,
          2,
        ),
      );
      await tester.pumpWidget(app(360, 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getCenter(find.text('René Röderstein')).dy,
        closeTo(
          tester.getCenter(find.byKey(const ValueKey('memberStatus'))).dy,
          2,
        ),
      );
      await tester.pumpWidget(app(240, 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('memberStatus'))).dy,
        greaterThan(tester.getBottomLeft(find.text('René Röderstein')).dy),
      );
      expect(find.text('Kontaktier mich gerne später'), findsOneWidget);
      expect(find.text('Status:'), findsNothing);
    },
  );
  testWidgets(
    'A previous person cannot acquire the status loaded for a new selection',
    (tester) async {
      final first = Completer<String?>();
      Widget app(String id, Future<String?> Function() load) => MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: MemberStatus(memberId: id, load: load),
        ),
      );
      await tester.pumpWidget(app('first', () => first.future));
      await tester.pumpWidget(app('second', () async => 'later'));
      await tester.pumpAndSettle();
      first.complete('coffee');
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.schedule), findsOneWidget);
      expect(find.byIcon(Icons.local_cafe_outlined), findsNothing);
    },
  );
}
