import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

abstract interface class BrandingStorage {
  Future<String?> read();
  Future<void> write(String value);
}

class FileBrandingStorage implements BrandingStorage {
  Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/crosschapp-branding.json',
  );

  @override
  Future<String?> read() async {
    final file = await _file();
    if (!await file.exists() || await file.length() > 4096) return null;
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

abstract interface class BrandingDownload {
  Future<Map<String, dynamic>> fetch();
}

class HttpBrandingDownload implements BrandingDownload {
  HttpBrandingDownload({this.clientFactory = http.Client.new});
  final http.Client Function() clientFactory;
  static final address = Uri.parse(
    'https://it.roederstein.de/api/plugins/crosschapp/public/v1/branding',
  );

  @override
  Future<Map<String, dynamic>> fetch() async {
    final client = clientFactory();
    try {
      return await (() async {
        final response = await client.send(
          http.Request('GET', address)
            ..followRedirects = false
            ..headers['Accept'] = 'application/json',
        );
        if (response.statusCode != 200 ||
            !(response.headers['content-type'] ?? '').contains(
              'application/json',
            ) ||
            (response.contentLength ?? 0) > 4096) {
          throw const FormatException('branding_response');
        }
        final bytes = <int>[];
        await for (final chunk in response.stream) {
          bytes.addAll(chunk);
          if (bytes.length > 4096) {
            throw const FormatException('branding_size');
          }
        }
        return Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
      })().timeout(const Duration(seconds: 8));
    } finally {
      client.close();
    }
  }
}

/// Only a small selection is synchronized. All images are bundled and work offline.
class BrandingSync extends ChangeNotifier {
  BrandingSync({
    BrandingStorage? storage,
    BrandingDownload? download,
    DateTime Function()? clock,
  }) : storage = storage ?? FileBrandingStorage(),
       download = download ?? HttpBrandingDownload(),
       clock = clock ?? DateTime.now;

  static const defaultId = 'logo-2';
  static const assets = {
    'logo-1': 'assets/branding/variants/crosschapp_mark_01_original.png',
    'logo-2': 'assets/branding/crosschapp_mark.png',
    'logo-3': 'assets/branding/variants/crosschapp_mark_03_bni_alternate.png',
  };
  final BrandingStorage storage;
  final BrandingDownload download;
  final DateTime Function() clock;
  String activeId = defaultId;
  String get asset => assets[activeId]!;
  bool _started = false, _disposed = false, _busy = false, _foreground = true;
  int _nextCheck = 0;

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    try {
      final saved = await storage.read();
      if (saved != null && !_disposed) {
        final value = jsonDecode(saved) as Map;
        if (value['schemaVersion'] == 1 &&
            assets.containsKey(value['activeId'])) {
          activeId = value['activeId'] as String;
          final next = value['nextCheck'];
          final now = clock().millisecondsSinceEpoch;
          if (next is int &&
              next >= 0 &&
              next <= now + const Duration(hours: 1).inMilliseconds) {
            _nextCheck = next;
          }
          notifyListeners();
        }
      }
    } catch (_) {
      // The bundled default stays usable if cache or platform storage is unavailable.
    }
    await synchronize();
  }

  Future<void> synchronize() async {
    if (!_started ||
        _disposed ||
        _busy ||
        !_foreground ||
        clock().millisecondsSinceEpoch < _nextCheck) {
      return;
    }
    _busy = true;
    try {
      final value = await download.fetch();
      if (_disposed) return;
      if (value['schemaVersion'] != 1 ||
          !assets.containsKey(value['activeId']) ||
          value['revision'] is! int ||
          (value['revision'] as int) < 0) {
        throw const FormatException('branding_configuration');
      }
      _nextCheck = clock().add(const Duration(hours: 1)).millisecondsSinceEpoch;
      await storage.write(
        jsonEncode({
          'schemaVersion': 1,
          'activeId': value['activeId'],
          'nextCheck': _nextCheck,
        }),
      );
      if (_disposed) return;
      activeId = value['activeId'] as String;
      notifyListeners();
    } catch (_) {
      _nextCheck = clock()
          .add(const Duration(minutes: 15))
          .millisecondsSinceEpoch;
      try {
        await storage.write(
          jsonEncode({
            'schemaVersion': 1,
            'activeId': activeId,
            'nextCheck': _nextCheck,
          }),
        );
      } catch (_) {
        // Keep the last complete selection; never retry on every rebuild.
      }
    } finally {
      _busy = false;
    }
  }

  void foreground(bool value) {
    _foreground = value;
    if (value) unawaited(synchronize());
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class BrandingScope extends InheritedNotifier<BrandingSync> {
  const BrandingScope({
    super.key,
    required BrandingSync sync,
    required super.child,
  }) : super(notifier: sync);
  static String assetOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BrandingScope>()
          ?.notifier
          ?.asset ??
      BrandingSync.assets[BrandingSync.defaultId]!;
}
