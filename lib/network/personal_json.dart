import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'strict_json.dart';

enum JsonWireFailure { network, invalid }

class JsonWireException implements Exception {
  const JsonWireException(this.failure);
  final JsonWireFailure failure;
}

class PersonalReply {
  const PersonalReply(this.status, this.json, this.retryAfter);
  final int status;
  final Map<String, dynamic>? json;
  final Duration? retryAfter;
}

/// Fixed HTTPS origin, personal Bearer only, no cookies, redirects or retries.
class PersonalJson {
  PersonalJson({http.Client Function()? clientFactory})
    : _factory = clientFactory ?? http.Client.new;
  final http.Client Function() _factory;
  static const host = 'it.roederstein.de';
  Future<PersonalReply> request(
    String method,
    String path, {
    String? token,
    Map<String, String>? query,
    Map<String, dynamic>? body,
    Map<String, String> headers = const {},
    int maximumBytes = 1048576,
  }) async {
    final client = _factory();
    try {
      return await (() async {
        final request = http.Request(method, Uri.https(host, path, query))
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
            ...headers,
          });
        if (token != null) request.headers['Authorization'] = 'Bearer $token';
        if (body != null) {
          request.headers['Content-Type'] = 'application/json';
          request.body = jsonEncode(body);
          if (request.bodyBytes.length > 4096) {
            throw const FormatException('request_too_large');
          }
        }
        final response = await client.send(request);
        final retry = int.tryParse(response.headers['retry-after'] ?? '');
        final delay = retry == null
            ? null
            : Duration(seconds: retry.clamp(1, 86400));
        final buffer = BytesBuilder(copy: false);
        Map<String, dynamic>? json;
        try {
          if ((response.contentLength ?? 0) > maximumBytes ||
              (response.headers['content-type'] ?? '')
                      .split(';')
                      .first
                      .trim()
                      .toLowerCase() !=
                  'application/json') {
            throw const FormatException('invalid_json_transport');
          }
          await for (final chunk in response.stream) {
            if (buffer.length + chunk.length > maximumBytes) {
              throw const FormatException('response_too_large');
            }
            buffer.add(chunk);
          }
          json = strictJsonObject(utf8.decode(buffer.takeBytes()));
          if (response.statusCode == 200) {
            final cache = (response.headers['cache-control'] ?? '')
                .toLowerCase()
                .split(',')
                .map((s) => s.trim())
                .toSet();
            if (!cache.containsAll({'private', 'no-store'})) {
              throw const FormatException('unsafe_personal_cache');
            }
          }
        } on FormatException {
          // A malformed error must still revoke an expired personal session.
          if (response.statusCode == 200) rethrow;
        }
        return PersonalReply(response.statusCode, json, delay);
      })().timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw const JsonWireException(JsonWireFailure.network);
    } on IOException {
      throw const JsonWireException(JsonWireFailure.network);
    } on http.ClientException {
      throw const JsonWireException(JsonWireFailure.network);
    } on FormatException {
      throw const JsonWireException(JsonWireFailure.invalid);
    } finally {
      client.close();
    }
  }
}
