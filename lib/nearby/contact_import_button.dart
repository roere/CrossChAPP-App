import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../members/member_photo.dart';
import '../members/member_profiles.dart';

/// Explicit export of an already selected, currently authorized nearby profile.
/// The receiving contacts app controls confirmation and persistence.
class ContactImportButton extends StatefulWidget {
  const ContactImportButton({
    super.key,
    required this.member,
    required this.isAllowed,
    this.photoLoader,
  });
  final MemberProfile member;
  final bool Function() isAllowed;
  final ProfilePhotoLoader? photoLoader;
  static const channel = MethodChannel('de.koenigsforst.bni_app/contacts');

  @override
  State<ContactImportButton> createState() => _ContactImportButtonState();
}

class _ContactImportButtonState extends State<ContactImportButton> {
  bool _busy = false;
  String? _failure;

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
          photo = await (widget.photoLoader ?? ProfilePhotoLoader()).load(
            member.photoUrl!,
          );
        } catch (_) {
          // A missing image must not prevent saving the released contact fields.
        }
      }
      if (!mounted || !widget.isAllowed() || widget.member != member) return;
      final opened = await ContactImportButton.channel.invokeMethod<bool>(
        'insert',
        {
          'name': member.name,
          'company': member.company,
          'phone': member.phone,
          'email': member.email,
          'website': member.website,
          'profileUrl': member.profileUrl,
          'street': member.street,
          'postalCode': member.postalCode,
          'city': member.city,
          'country': member.country,
          'notes': [
            if (member.category != null)
              '${strings.memberCategory}: ${member.category}',
            if (member.description != null) member.description!,
          ].join('\n\n'),
          'photo': photo,
        },
      );
      if (opened != true) throw StateError('contact_editor_unavailable');
    } catch (_) {
      if (mounted && widget.isAllowed()) {
        setState(() => _failure = strings.contactImportFailed);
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
        setState(() => _failure = strings.contactCallFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (widget.member.phone?.trim().isNotEmpty == true)
            IconButton(
              key: const ValueKey('callNearbyContact'),
              onPressed: _busy ? null : _dial,
              icon: const Icon(Icons.phone_outlined),
              tooltip: AppLocalizations.of(context).contactCall,
              color: Theme.of(context).colorScheme.primary,
            ),
          IconButton(
            key: const ValueKey('importNearbyContact'),
            onPressed: _busy ? null : _insert,
            icon: const Icon(Icons.file_download_outlined),
            tooltip: AppLocalizations.of(context).contactImport,
            color: Theme.of(context).colorScheme.primary,
          ),
        ],
      ),
      if (_failure != null) ...[
        const SizedBox(height: 8),
        Semantics(liveRegion: true, child: Text(_failure!)),
      ],
    ],
  );
}
