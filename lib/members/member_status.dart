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

AccountStatusOption? accountStatusOption(String? value) =>
    LocalAccountStatusSource.options
        .where((option) => option.id == value)
        .firstOrNull;

/// A read-only profile value. Missing legacy/unauthorized values stay absent.
class MemberStatus extends StatefulWidget {
  const MemberStatus({
    super.key,
    required this.memberId,
    this.value,
    this.load,
    this.leading,
  });
  final String memberId;
  final String? value;
  final Future<String?> Function()? load;
  final Widget? leading;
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
    if (oldWidget.memberId != widget.memberId ||
        oldWidget.value != widget.value) {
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
    final option = accountStatusOption(id);
    if (option == null) return widget.leading ?? const SizedBox.shrink();
    final strings = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final badge = Container(
      key: const ValueKey('memberStatus'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .65),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .06),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(accountStatusIcon(option.icon), size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              strings.catalog.text(strings.localeName, option.labelKey),
            ),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (widget.leading != null &&
            constraints.hasBoundedWidth &&
            constraints.maxWidth >= 240 &&
            MediaQuery.textScalerOf(context).scale(14) <= 21) {
          return Row(
            children: [
              Flexible(flex: 3, child: widget.leading!),
              const SizedBox(width: 12),
              Flexible(flex: 2, child: badge),
            ],
          );
        }
        return Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [if (widget.leading != null) widget.leading!, badge],
        );
      },
    );
  }
}
