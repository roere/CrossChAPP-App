import 'dart:convert';

import 'package:bni_app/l10n/app_strings.dart';
import 'package:bni_app/members/member_photo.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'support/members_fixtures.dart';

void main() {
  test(
    'Real-source JPEG with no Content-Type is accepted by signature',
    () async {
      final loader = ProfilePhotoLoader(
        clientFactory: () => MockClient((r) async {
          expect(r.headers['User-Agent'], 'de.koenigsforst.bni_app');
          return http.Response.bytes([0xff, 0xd8, 0xff, 0xe0, 0], 200);
        }),
      );
      expect(await loader.load('https://example.org/photo'), isNotNull);
    },
  );

  test(
    'Unknown data without Content-Type is never treated as a photo',
    () async {
      final loader = ProfilePhotoLoader(
        clientFactory: () => MockClient(
          (_) async => http.Response.bytes([60, 104, 116, 109, 108, 62], 200),
        ),
      );
      expect(await loader.load('https://example.org/photo'), isNull);
    },
  );

  test('Profile photo permits only public credential-free HTTPS URLs', () {
    for (final url in [
      'http://example.org/a.png',
      'https://user:pass@example.org/a',
      'https://localhost/a',
      'https://127.0.0.1/a',
      'https://example.org/a?token=private',
      'https://example.org/a?value=%FF',
      'https://example.org/a?value=%C3%28',
    ]) {
      final json = profileJson();
      json['members'][0]['photo_url'] = url;
      expect(
        MemberSnapshot.fromJson(
          json,
          chapterId: '44628',
        ).members.first.photoUrl,
        isNull,
      );
    }
    final json = profileJson();
    json['members'][0]['photo_url'] = 'https://example.org/photo.png';
    expect(
      MemberSnapshot.fromJson(json, chapterId: '44628').members.first.photoUrl,
      'https://example.org/photo.png',
    );
  });

  test(
    'Image transport sends no session headers and follows no redirects',
    () async {
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final loader = ProfilePhotoLoader(
        clientFactory: () => MockClient((r) async {
          expect(r.headers['Authorization'], isNull);
          expect(r.headers['Cookie'], isNull);
          expect(r.followRedirects, isFalse);
          expect(r.bodyBytes, isEmpty);
          return http.Response.bytes(
            bytes,
            200,
            headers: {'content-type': 'image/png'},
          );
        }),
      );
      expect(await loader.load('https://example.org/a.png'), bytes);
      expect(await loader.load('http://example.org/a.png'), isNull);
    },
  );

  test(
    'Failed, oversized, non-image and redirect responses use placeholders',
    () async {
      for (final (status, type, body) in [
        (302, 'image/png', [1]),
        (404, 'image/png', [1]),
        (200, 'text/html', [1]),
        (200, 'image/png', List.filled(2 * 1024 * 1024 + 1, 0)),
      ]) {
        final loader = ProfilePhotoLoader(
          clientFactory: () => MockClient(
            (_) async => http.Response.bytes(
              body,
              status,
              headers: {'content-type': type},
            ),
          ),
        );
        expect(await loader.load('https://example.org/a.png'), isNull);
      }
    },
  );

  testWidgets(
    'Unavailable and undecodable photos have an accessible fallback',
    (tester) async {
      final loader = ProfilePhotoLoader(
        clientFactory: () => MockClient(
          (_) async => http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'image/png'},
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: SizedBox(
            width: 192,
            height: 192,
            child: MemberPhoto(
              url: 'https://example.org/a.png',
              loader: loader,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Kein Profilfoto verfügbar'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
