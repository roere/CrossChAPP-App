import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../members/member_photo.dart';
import '../members/member_profiles.dart';
import 'contact_actions.dart';
import 'contact_export_data.dart';
import 'contact_messenger_icon.dart';

/// Explicit actions for a currently authorized profile, in details or roster cards.
/// The receiving app controls calls, messages and contact persistence.
class ContactImportButton extends StatefulWidget {
  const ContactImportButton({
    super.key,
    required this.member,
    required this.isAllowed,
    this.photoLoader,
    this.loadPhoto,
    this.compact = false,
  });
  final MemberProfile member;
  final bool Function() isAllowed;
  final ProfilePhotoLoader? photoLoader;
  final Future<Uint8List?> Function()? loadPhoto;

  /// Keep one accessible icon row inside narrow cards; scroll it horizontally.
  final bool compact;
  static const channel = MethodChannel('de.koenigsforst.bni_app/contacts');

  @override
  State<ContactImportButton> createState() => _ContactImportButtonState();
}

class _ContactImportButtonState extends State<ContactImportButton> {
  bool _busy = false;
  String? _failure;

  void _reportFailure(String message) {
    if (widget.compact) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } else {
      setState(() => _failure = message);
    }
  }

  Future<void> _insert() async {
    if (_busy || !widget.isAllowed()) return;
    final member = widget.member;
    final strings = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      Uint8List? photo = member.photoBytes;
      if (photo == null && member.photoUrl != null) {
        try {
          photo = widget.loadPhoto == null
              ? await (widget.photoLoader ?? ProfilePhotoLoader()).load(
                  member.photoUrl!,
                )
              : await widget.loadPhoto!();
        } catch (_) {
          // A missing image must not prevent saving the released contact fields.
        }
      }
      if (!mounted || !widget.isAllowed() || widget.member != member) return;
      final opened = await ContactImportButton.channel.invokeMethod<bool>(
        'insert',
        releasedContactData(member, strings, photo: photo),
      );
      if (opened != true) throw StateError('contact_editor_unavailable');
    } catch (_) {
      if (mounted && widget.isAllowed()) {
        _reportFailure(strings.contactImportFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dial() async {
    final phone = widget.member.phone?.trim();
    if (_busy || !widget.isAllowed() || phone == null || phone.isEmpty) return;
    final strings = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final opened = await ContactImportButton.channel.invokeMethod<bool>(
        'dial',
        {'phone': phone},
      );
      if (opened != true) throw StateError('phone_app_unavailable');
    } catch (_) {
      if (mounted && widget.isAllowed()) {
        _reportFailure(strings.contactCallFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAction(
    String method,
    String field,
    String value,
    String failure,
  ) async {
    if (_busy || !widget.isAllowed()) return;
    final member = widget.member;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final opened = await ContactImportButton.channel.invokeMethod<bool>(
        method,
        {field: value},
      );
      if (opened != true) throw StateError('contact_action_unavailable');
    } catch (_) {
      if (mounted && widget.isAllowed() && identical(widget.member, member)) {
        _reportFailure(failure);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final email = contactEmailAddress(widget.member.email);
    final mobile = contactMobileNumber(
      widget.member.phone,
      countryCode: widget.member.country,
    );
    final actions = <Widget>[
      if (widget.member.phone?.trim().isNotEmpty == true)
        IconButton(
          key: const ValueKey('callNearbyContact'),
          onPressed: _busy ? null : _dial,
          icon: const Icon(Icons.phone_outlined),
          tooltip: AppLocalizations.of(context).contactCall,
          color: Theme.of(context).colorScheme.primary,
        ),
      if (email != null)
        IconButton(
          key: const ValueKey('emailNearbyContact'),
          onPressed: _busy
              ? null
              : () => _openAction(
                  'email',
                  'email',
                  email,
                  strings.contactEmailFailed,
                ),
          icon: const Icon(Icons.email_outlined),
          tooltip: strings.contactEmail,
          color: Theme.of(context).colorScheme.primary,
        ),
      if (mobile != null) ...[
        IconButton(
          key: const ValueKey('whatsappNearbyContact'),
          onPressed: _busy
              ? null
              : () => _openAction(
                  'whatsapp',
                  'phone',
                  mobile,
                  strings.contactWhatsAppFailed,
                ),
          icon: const ContactMessengerIcon(signal: false),
          tooltip: strings.contactWhatsApp,
          color: Theme.of(context).colorScheme.primary,
        ),
        IconButton(
          key: const ValueKey('signalNearbyContact'),
          onPressed: _busy
              ? null
              : () => _openAction(
                  'signal',
                  'phone',
                  mobile,
                  strings.contactSignalFailed,
                ),
          icon: const ContactMessengerIcon(signal: true),
          tooltip: strings.contactSignal,
          color: Theme.of(context).colorScheme.primary,
        ),
      ],
      IconButton(
        key: const ValueKey('importNearbyContact'),
        onPressed: _busy ? null : _insert,
        icon: const Icon(Icons.file_download_outlined),
        tooltip: AppLocalizations.of(context).contactImport,
        color: Theme.of(context).colorScheme.primary,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.compact)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          )
        else
          Wrap(alignment: WrapAlignment.end, children: actions),
        if (_failure != null) ...[
          const SizedBox(height: 8),
          Semantics(liveRegion: true, child: Text(_failure!)),
        ],
      ],
    );
  }
}
