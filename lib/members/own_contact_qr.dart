import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../l10n/app_strings.dart';
import '../local_connect/self_profile.dart';
import '../nearby/contact_import_button.dart';
import 'contact_vcard.dart';
import 'member_profiles.dart';
import 'members_controller.dart';

/// The same action in every view always shares the signed-in owner's released
/// fields, irrespective of the selected chapter member or open foreign profile.
class OwnContactQrAction extends StatelessWidget {
  const OwnContactQrAction({
    super.key,
    required this.controller,
    this.loadProfile,
  });
  final MembersController controller;
  final Future<void> Function()? loadProfile;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => !controller.authenticated
        ? const SizedBox.shrink()
        : IconButton(
            key: const ValueKey('ownContactQrAction'),
            tooltip: AppLocalizations.of(context).contactQrTitle,
            icon: const Icon(Icons.qr_code),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => OwnContactQrPage(
                  controller: controller,
                  loadProfile:
                      loadProfile ??
                      () => controller.loadOwnProfile(AppBaseSelfProfile()),
                ),
              ),
            ),
          ),
  );
}

class OwnContactQrPage extends StatefulWidget {
  const OwnContactQrPage({
    super.key,
    required this.controller,
    required this.loadProfile,
  });
  final MembersController controller;
  final Future<void> Function() loadProfile;
  @override
  State<OwnContactQrPage> createState() => _OwnContactQrPageState();
}

class _OwnContactQrPageState extends State<OwnContactQrPage> {
  late final _token = widget.controller.session?.token;
  bool _loading = true, _exporting = false;
  String? _document;
  QrImage? _image;
  @override
  void initState() {
    super.initState();
    // Loading may synchronously notify the owner controller. Start after the
    // route's first frame, so the existing account/map listeners can rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  bool get _allowed =>
      _token != null && widget.controller.session?.token == _token;
  MemberProfile? get _profile =>
      _allowed ? widget.controller.ownReleasedProfile : null;

  Future<void> _load() async {
    try {
      await widget.loadProfile();
    } catch (_) {
      /* Use an authorized offline copy. */
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _export(
    MemberProfile profile,
    String document, {
    required bool share,
  }) async {
    if (_exporting || !identical(_profile, profile)) return;
    setState(() => _exporting = true);
    try {
      final result = await ContactImportButton.channel.invokeMethod<String>(
        share ? 'shareContactVcard' : 'saveContactVcard',
        {'document': document},
      );
      if (!(share ? {'opened', 'cancelled'} : {'saved', 'cancelled'}).contains(
        result,
      )) {
        throw StateError('export_contact');
      }
    } catch (_) {
      if (mounted && identical(_profile, profile)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              share
                  ? AppLocalizations.of(context).contactQrShareFailed
                  : AppLocalizations.of(context).contactQrSaveFailed,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final strings = AppLocalizations.of(context), profile = _profile;
      String? document;
      var invalid = false;
      if (!_loading && profile != null) {
        try {
          document = releasedContactVcard(
            profile,
            chapterName: widget.controller.selfProfile?.card.chapter,
          );
        } catch (_) {
          invalid = true;
        }
      }
      if (document != _document) {
        _document = document;
        _image = null;
        if (document != null) {
          try {
            _image = contactQrImage(document);
          } on ContactQrTooLarge {
            /* Full VCF below. */
          }
        }
      }
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.white,
          systemNavigationBarColor: Colors.white,
        ),
        child: Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            title: Text(strings.contactQrTitle),
            leading: IconButton(
              tooltip: strings.close,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          body: SafeArea(
            child: _loading && _allowed
                ? const Center(child: CircularProgressIndicator())
                : profile == null || invalid || document == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(strings.contactQrUnavailable),
                    ),
                  )
                : _image != null
                ? LayoutBuilder(
                    builder: (context, box) {
                      final extent = math.min(box.maxWidth, box.maxHeight);
                      return Center(
                        child: Semantics(
                          label: strings.contactQrTitle,
                          image: true,
                          child: SizedBox.square(
                            dimension: extent,
                            child: CustomPaint(
                              key: const ValueKey('ownContactQrImage'),
                              painter: ContactQrPainter(
                                _image!,
                                MediaQuery.devicePixelRatioOf(context),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  )
                : Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(strings.contactQrTooLarge),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            key: const ValueKey('shareOwnContactVcard'),
                            onPressed: _exporting
                                ? null
                                : () =>
                                      _export(profile, document!, share: true),
                            icon: const Icon(Icons.share_outlined),
                            label: Text(strings.contactQrShare),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            key: const ValueKey('saveOwnContactVcard'),
                            onPressed: _exporting
                                ? null
                                : () =>
                                      _export(profile, document!, share: false),
                            icon: const Icon(Icons.file_download_outlined),
                            label: Text(strings.contactQrSave),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      );
    },
  );
}

/// Four clear modules on every edge; integer physical pixels prevent blurred
/// modules at arbitrary screen density. No photo/logo overlays the QR data.
class ContactQrPainter extends CustomPainter {
  ContactQrPainter(this.image, this.pixelRatio);
  final QrImage image;
  final double pixelRatio;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final count = image.moduleCount + 8;
    final cell =
        (size.shortestSide * pixelRatio / count).floorToDouble() / pixelRatio;
    if (cell <= 0) return;
    final x =
        ((size.width - count * cell) * pixelRatio / 2).floorToDouble() /
        pixelRatio;
    final y =
        ((size.height - count * cell) * pixelRatio / 2).floorToDouble() /
        pixelRatio;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(
              x + (col + 4) * cell,
              y + (row + 4) * cell,
              cell,
              cell,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(ContactQrPainter old) =>
      old.image != image || old.pixelRatio != pixelRatio;
}
