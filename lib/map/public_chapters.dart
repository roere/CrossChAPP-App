import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'chapter_meetings.dart';

enum ChapterFailure { network, unavailable, rateLimited, invalidResponse }

class ChapterException implements Exception {
  const ChapterException(this.failure, {this.retryAfter});
  final ChapterFailure failure;
  final Duration? retryAfter;
}

abstract interface class ChapterSource {
  Future<ChapterMeetingSnapshot> load();
}

/// A separate anonymous transport: never receives a personal or machine token.
class PublicChapterSource implements ChapterSource {
  PublicChapterSource({http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? http.Client.new;

  static final endpoint = Uri.https(
    'it.roederstein.de',
    '/api/plugins/bni-connector/public/v1/chapter-meetings',
  );
  final http.Client Function() _clientFactory;

  @override
  Future<ChapterMeetingSnapshot> load() async {
    final client = _clientFactory();
    try {
      return await (() async {
        final request = http.Request('GET', endpoint)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json';
        final response = await client.send(request);
        if (response.statusCode == 429) {
          final value = response.headers['retry-after'];
          final seconds = int.tryParse(value ?? '');
          Duration? wait;
          if (seconds != null && seconds >= 0) {
            wait = Duration(seconds: seconds);
          } else if (value != null) {
            try {
              wait = HttpDate.parse(value).difference(DateTime.now().toUtc());
            } on HttpException {
              // Malformed HTTP dates also use the documented default.
            } on FormatException {
              // Use the documented default for an invalid Retry-After header.
            }
          }
          throw ChapterException(
            ChapterFailure.rateLimited,
            retryAfter: wait != null && !wait.isNegative
                ? wait
                : const Duration(seconds: 60),
          );
        }
        if (response.statusCode == 503 || response.statusCode == 404) {
          throw const ChapterException(ChapterFailure.unavailable);
        }
        if (response.statusCode != 200 ||
            !(response.headers['content-type'] ?? '').toLowerCase().startsWith(
              'application/json',
            )) {
          throw const ChapterException(ChapterFailure.invalidResponse);
        }
        const maximum = 2 * 1024 * 1024;
        if ((response.contentLength ?? 0) > maximum) {
          throw const ChapterException(ChapterFailure.invalidResponse);
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > maximum) {
            throw const ChapterException(ChapterFailure.invalidResponse);
          }
          bytes.add(chunk);
        }
        final json = jsonDecode(utf8.decode(bytes.takeBytes()));
        if (json is! Map<String, dynamic>) {
          throw const ChapterException(ChapterFailure.invalidResponse);
        }
        return ChapterMeetingSnapshot.fromJson(json);
      })().timeout(const Duration(seconds: 15));
    } on ChapterException {
      rethrow;
    } on FormatException {
      throw const ChapterException(ChapterFailure.invalidResponse);
    } on TimeoutException {
      throw const ChapterException(ChapterFailure.network);
    } on IOException {
      throw const ChapterException(ChapterFailure.network);
    } on http.ClientException {
      throw const ChapterException(ChapterFailure.network);
    } finally {
      client.close();
    }
  }
}

/// Public map data has no relationship to a member session or its permissions.
class ChaptersController extends ChangeNotifier {
  ChaptersController(this._source, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final ChapterSource _source;
  final DateTime Function() _now;
  ChapterMeetingSnapshot? snapshot;
  ChapterFailure? error;
  bool busy = false;
  bool _disposed = false;
  DateTime? _lastAttempt;
  DateTime? _lastSuccess;
  DateTime? _retryAt;

  Future<void> refresh({bool force = false}) async {
    final now = _now();
    if (_disposed || busy || (_retryAt != null && now.isBefore(_retryAt!))) {
      return;
    }
    if (!force &&
        ((_lastSuccess != null &&
                now.difference(_lastSuccess!) < const Duration(minutes: 15)) ||
            (_lastAttempt != null &&
                now.difference(_lastAttempt!) < const Duration(minutes: 1)))) {
      return;
    }
    _lastAttempt = now;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final result = await _source.load();
      if (_disposed) return;
      snapshot = result;
      _lastSuccess = _now();
      _retryAt = null;
    } on ChapterException catch (failure) {
      if (_disposed) return;
      error = failure.failure;
      if (failure.failure == ChapterFailure.rateLimited) {
        _retryAt = _now().add(
          failure.retryAfter ?? const Duration(seconds: 60),
        );
      }
      // Keep the last successful public snapshot during a transient failure.
    } finally {
      if (!_disposed) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
