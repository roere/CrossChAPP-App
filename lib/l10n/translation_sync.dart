import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../updates/installed_release.dart';
import 'translation_catalog.dart';
import 'translation_release.dart';

abstract interface class TranslationStorage {
  Future<String?> read();
  Future<void> write(String value);
}

class FileTranslationStorage implements TranslationStorage {
  Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/crosschapp-translations.json',
  );
  @override
  Future<String?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    if (await file.length() > TranslationCatalog.maxBytes + 1024) return null;
    return file.readAsString();
  }

  @override
  Future<void> write(String value) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.pending');
    try {
      await temporary.writeAsString(value, flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

abstract interface class TranslationDownload {
  Future<String> fetch(void Function(int received, int? total) progress);
}

class HttpTranslationDownload implements TranslationDownload {
  static final address = Uri.parse(
    'https://it.roederstein.de/api/plugins/crosschapp/public/v1/translations',
  );
  HttpTranslationDownload({this.clientFactory = http.Client.new});
  final http.Client Function() clientFactory;
  @override
  Future<String> fetch(void Function(int, int?) progress) async {
    final client = clientFactory();
    try {
      return await (() async {
        final request = http.Request('GET', address)..followRedirects = false;
        request.headers['Accept'] = 'application/json';
        request.headers['Accept-Encoding'] = 'identity';
        final response = await client.send(request);
        if (response.statusCode != 200 ||
            !(response.headers['content-type'] ?? '').toLowerCase().contains(
              'application/json',
            )) {
          throw const FormatException('translation_response');
        }
        final length = response.contentLength;
        if (length != null && length > TranslationCatalog.maxBytes) {
          throw const FormatException('translation_size');
        }
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 10),
        )) {
          bytes.addAll(chunk);
          if (bytes.length > TranslationCatalog.maxBytes) {
            throw const FormatException('translation_size');
          }
          progress(bytes.length, length);
        }
        if (length != null && bytes.length != length) {
          throw const FormatException('translation_truncated');
        }
        return utf8.decode(bytes, allowMalformed: false);
      })().timeout(const Duration(seconds: 30));
    } finally {
      client.close();
    }
  }
}

/// A failed sync never marks a release complete or replaces a usable snapshot.
class TranslationSync extends ChangeNotifier {
  TranslationSync({
    InstalledReleaseService? release,
    TranslationStorage? storage,
    TranslationDownload? download,
    this.retryDelay = const Duration(minutes: 1),
  }) : release = release ?? AndroidInstalledRelease(),
       storage = storage ?? FileTranslationStorage(),
       download = download ?? HttpTranslationDownload();
  final InstalledReleaseService release;
  final TranslationStorage storage;
  final TranslationDownload download;
  final Duration retryDelay;
  TranslationCatalog catalog = TranslationCatalog.bundled;
  bool downloading = false;
  double? progress;
  int? _version;
  bool _complete = false,
      _disposed = false,
      _started = false,
      _foreground = true;
  Timer? _retry;
  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      _version = Platform.isIOS
          ? translationReleaseCode
          : (await release.version())?.code;
      if (_version == null || _disposed) return;
      final saved = await storage.read();
      if (saved != null) {
        try {
          final value = jsonDecode(saved) as Map;
          if (value['release'] == _version) {
            catalog = TranslationCatalog.parse(value['catalog']);
            _complete = true;
            _notify();
            return;
          }
        } catch (_) {
          /* Bundled snapshot is complete and matches this APK. */
        }
      }
    } catch (_) {
      /* Missing platform bridge or unavailable storage: keep APK bundle. */
    }
    if (_version != null) await synchronize();
  }

  Future<void> synchronize() async {
    if (_version == null ||
        _complete ||
        downloading ||
        _disposed ||
        !_foreground) {
      return;
    }
    _retry?.cancel();
    downloading = true;
    progress = null;
    _notify();
    try {
      final source = await download.fetch((received, total) {
        if (_disposed) return;
        progress = total == null || total == 0
            ? null
            : (received / total).clamp(0, 1);
        _notify();
      });
      final next = TranslationCatalog.decode(source);
      await storage.write(
        jsonEncode({'release': _version, 'catalog': next.data}),
      );
      if (_disposed) return;
      catalog = next;
      _complete = true;
    } catch (_) {
      /* A partial download/write never becomes the active snapshot. */
    } finally {
      downloading = false;
      progress = null;
      _notify();
      if (!_complete && !_disposed && _foreground) {
        _retry = Timer(retryDelay, () => unawaited(synchronize()));
      }
    }
  }

  void foreground(bool value) {
    _foreground = value;
    if (!value) {
      _retry?.cancel();
    } else {
      unawaited(synchronize());
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    super.dispose();
  }
}
