import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';

/// Acknowledgement covers this displayed document, never an implicit beta opt-in.
class PrivacyNotice {
  const PrivacyNotice(this.language, this.body);
  static const policyId = 'crosschapp-privacy-2026-12-31-v1';
  factory PrivacyNotice.localized(AppLocalizations strings) =>
      PrivacyNotice(strings.localeName, strings.privacyPolicyBody);
  final String language;
  final String body;
  String get digest => sha256.convert(utf8.encode(body)).toString();
  Map<String, Object> decision(String purpose, bool enabled) => {
    'policy_id': policyId,
    'language': language,
    'document_sha256': digest,
    'purpose': purpose,
    'enabled': enabled,
  };
}

Future<bool> showPrivacyNotice(
  BuildContext context, {
  bool acknowledgement = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _PrivacyNoticeDialog(acknowledgement: acknowledgement),
    ) ??
    false;

class PrivacyNoticeAction extends StatelessWidget {
  const PrivacyNoticeAction({super.key, this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('privacyInfo'),
    tooltip: AppLocalizations.of(context).privacyInfo,
    onPressed: onPressed ?? () => showPrivacyNotice(context),
    icon: const Icon(Icons.info_outline),
  );
}

class _PrivacyNoticeDialog extends StatefulWidget {
  const _PrivacyNoticeDialog({required this.acknowledgement});
  final bool acknowledgement;
  @override
  State<_PrivacyNoticeDialog> createState() => _PrivacyNoticeDialogState();
}

class _PrivacyNoticeDialogState extends State<_PrivacyNoticeDialog> {
  bool accepted = false;
  String? _documentDigest;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final digest = PrivacyNotice.localized(AppLocalizations.of(context)).digest;
    if (_documentDigest != digest) accepted = false;
    _documentDigest = digest;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return Dialog.fullscreen(
      key: const ValueKey('privacyNoticeDialog'),
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(strings.privacyPolicyTitle),
          actions: [
            IconButton(
              key: const ValueKey('closePrivacyNotice'),
              tooltip: strings.close,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  key: const ValueKey('privacyNoticeScroll'),
                  padding: const EdgeInsets.all(24),
                  child: SelectionArea(child: Text(strings.privacyPolicyBody)),
                ),
              ),
              if (widget.acknowledgement)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    children: [
                      CheckboxListTile(
                        key: const ValueKey('privacyDialogAccept'),
                        value: accepted,
                        title: Text(strings.privacyAccept),
                        controlAffinity: ListTileControlAffinity.leading,
                        onChanged: (value) =>
                            setState(() => accepted = value == true),
                      ),
                      FilledButton(
                        key: const ValueKey('confirmPrivacyNotice'),
                        onPressed: accepted
                            ? () => Navigator.of(context).pop(true)
                            : null,
                        child: Text(strings.privacyConfirm),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
