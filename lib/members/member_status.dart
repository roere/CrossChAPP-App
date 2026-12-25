import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'account_status.dart';

IconData accountStatusIcon(String name) => switch (name) {
  'available' => Icons.check_circle_outline,
  'coffee' => Icons.local_cafe_outlined,
  'one_to_one' => Icons.people_outline,
  'later' => Icons.schedule,
  _ => Icons.info_outline,
};

/// A read-only profile value. Missing legacy/unauthorized values stay absent.
class MemberStatus extends StatefulWidget {
  const MemberStatus({
    super.key,
    required this.memberId,
    this.value,
    this.load,
  });
  final String memberId;
  final String? value;
  final Future<String?> Function()? load;
  @override
  State<MemberStatus> createState() => _MemberStatusState();
}

class _MemberStatusState extends State<MemberStatus> {
  String? _loaded;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void didUpdateWidget(MemberStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.memberId != widget.memberId) {
      _loaded = null;
      unawaited(_read());
    }
  }

  Future<void> _read() async {
    final generation = ++_generation;
    if (widget.value != null || widget.load == null) return;
    try {
      final value = await widget.load!();
      if (mounted && generation == _generation) setState(() => _loaded = value);
    } catch (_) {
      /* A missing status never hides an otherwise usable profile. */
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.value ?? _loaded;
    final option = LocalAccountStatusSource.options
        .where((option) => option.id == id)
        .firstOrNull;
    if (option == null) return const SizedBox.shrink();
    final strings = AppLocalizations.of(context);
    return Padding(
      key: const ValueKey('memberStatus'),
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.accountStatusLabel),
          const SizedBox(width: 8),
          Icon(accountStatusIcon(option.icon)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              strings.catalog.text(strings.localeName, option.labelKey),
            ),
          ),
        ],
      ),
    );
  }
}
