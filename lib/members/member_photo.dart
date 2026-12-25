import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'member_profiles.dart';

/// A separate credential-free image request; persistence is handled by the vault.
class ProfilePhotoLoader {
  ProfilePhotoLoader({http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? http.Client.new;
  final http.Client Function() _clientFactory;

  Future<Uint8List?> load(String url) async {
    final address = safeProfilePhotoAddress(url);
    if (address == null) return null;
    final client = _clientFactory();
    try {
      return await (() async {
        final request = http.Request('GET', Uri.parse(address))
          ..followRedirects = false
          ..headers['Accept'] = 'image/*'
          ..headers['User-Agent'] = 'de.koenigsforst.bni_app';
        final response = await client.send(request);
        const maximum = 2 * 1024 * 1024;
        final type = (response.headers['content-type'] ?? '')
            .toLowerCase()
            .split(';')
            .first
            .trim();
        if (response.statusCode != 200 ||
            (type.isNotEmpty &&
                !type.startsWith('image/') &&
                type != 'application/octet-stream') ||
            (response.contentLength ?? 0) > maximum) {
          return null;
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > maximum) return null;
          bytes.add(chunk);
        }
        final result = bytes.takeBytes();
        return _recognizedImage(result) ? result : null;
      })().timeout(const Duration(seconds: 10));
    } on IOException {
      return null;
    } on http.ClientException {
      return null;
    } on TimeoutException {
      return null;
    } finally {
      client.close();
    }
  }
}

bool _recognizedImage(Uint8List bytes) {
  bool starts(List<int> magic) =>
      bytes.length >= magic.length &&
      Iterable<int>.generate(magic.length).every((i) => bytes[i] == magic[i]);
  return starts([0xff, 0xd8, 0xff]) ||
      starts([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) ||
      starts([0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) ||
      starts([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]) ||
      (starts([0x52, 0x49, 0x46, 0x46]) &&
          bytes.length >= 12 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50);
}

class MemberPhoto extends StatefulWidget {
  const MemberPhoto({
    super.key,
    required this.url,
    this.loader,
    this.bytes,
    this.revision,
    this.bytesLoader,
    this.retainImageDuringRefresh = false,
    this.placeholder,
  });
  final String? url;
  final Uint8List? bytes;
  final ProfilePhotoLoader? loader;
  final String? revision;
  final Future<Uint8List?> Function()? bytesLoader;
  final bool retainImageDuringRefresh;
  final Widget? placeholder;

  @override
  State<MemberPhoto> createState() => _MemberPhotoState();
}

class _MemberPhotoState extends State<MemberPhoto> {
  ImageProvider? _image;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(MemberPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.revision != widget.revision ||
        oldWidget.bytes != widget.bytes) {
      if (!widget.retainImageDuringRefresh ||
          (widget.url == null && widget.bytes == null)) {
        unawaited(_image?.evict());
        _image = null;
      }
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    if (widget.url == null && widget.bytes == null) return;
    final bytes =
        widget.bytes ??
        await (widget.bytesLoader?.call() ??
            (widget.loader ?? ProfilePhotoLoader()).load(widget.url!));
    if (!mounted || generation != _generation || bytes == null) return;
    final previous = _image;
    final next = ResizeImage(
      MemoryImage(bytes),
      width: 384,
      height: 384,
      policy: ResizeImagePolicy.fit,
    );
    if (previous == next) return;
    setState(() => _image = next);
    unawaited(previous?.evict());
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_image?.evict());
    _image = null;
    super.dispose();
  }

  Widget _placeholder(BuildContext context) =>
      widget.placeholder ??
      Semantics(
        label: AppLocalizations.of(context).memberPhotoUnavailable,
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(child: Icon(Icons.person_outline, size: 48)),
        ),
      );

  @override
  Widget build(BuildContext context) => _image == null
      ? _placeholder(context)
      : Image(
          image: _image!,
          gaplessPlayback: widget.retainImageDuringRefresh,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (context, _, _) => _placeholder(context),
        );
}
