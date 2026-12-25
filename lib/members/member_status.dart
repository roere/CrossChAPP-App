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

AccountStatusOption? accountStatusOption(
  String? value, {
  List<AccountStatusOption> options = LocalAccountStatusSource.options,
}) => options.where((option) => option.id == value).firstOrNull;

/// A read-only profile value. Missing legacy/unauthorized values stay absent.
class MemberStatus extends StatefulWidget {
  const MemberStatus({
    super.key,
    required this.memberId,
    this.value,
    this.load,
    this.leading,
    this.source = const LocalAccountStatusSource(),
  });
  final String memberId;
  final String? value;
  final Future<String?> Function()? load;
  final Widget? leading;
  final AccountStatusSource source;
  @override
  State<MemberStatus> createState() => _MemberStatusState();
}

class _MemberStatusState extends State<MemberStatus> {
  String? _loaded;
  int _generation = 0;
  int _sourceGeneration = 0;
  List<AccountStatusOption> _options = LocalAccountStatusSource.options;
  @override
  void initState() {
    super.initState();
    unawaited(_read());
    unawaited(_readOptions());
  }

  @override
  void didUpdateWidget(MemberStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _options = LocalAccountStatusSource.options;
      unawaited(_readOptions());
    }
    if (oldWidget.memberId != widget.memberId ||
        oldWidget.value != widget.value) {
      _loaded = null;
      unawaited(_read());
    }
  }

  Future<void> _readOptions() async {
    final generation = ++_sourceGeneration;
    try {
      final options = await widget.source.load();
      if (mounted &&
          generation == _sourceGeneration &&
          options.isNotEmpty &&
          options.map((o) => o.id).toSet().length == options.length) {
        setState(() => _options = List.unmodifiable(options));
      }
    } catch (_) {
      // Offline future sources retain the complete bundled presentation.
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
    final option = accountStatusOption(id, options: _options);
    if (option == null) return widget.leading ?? const SizedBox.shrink();
    final strings = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final badge = Container(
      key: const ValueKey('memberStatus'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: switch (option.highlight) {
          AccountStatusHighlight.green => const Color(
            0xFF087F5B,
          ).withValues(alpha: .14),
          AccountStatusHighlight.red => const Color(
            0xFFCF1633,
          ).withValues(alpha: .12),
          AccountStatusHighlight.transparent =>
            colors.surfaceContainerHighest.withValues(alpha: .65),
        },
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
