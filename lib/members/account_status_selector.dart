import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'account_status.dart';

class AccountStatusSelector extends StatefulWidget {
  const AccountStatusSelector({
    super.key,
    required this.accountId,
    this.source = const LocalAccountStatusSource(),
    this.store,
  });

  final String accountId;
  final AccountStatusSource source;
  final AccountStatusStore? store;

  @override
  State<AccountStatusSelector> createState() => _AccountStatusSelectorState();
}

class _AccountStatusSelectorState extends State<AccountStatusSelector> {
  late AccountStatusStore _store;
  List<AccountStatusOption> _options = LocalAccountStatusSource.options;
  String _selected = LocalAccountStatusSource.options.first.id;
  bool _loading = true;
  bool _saving = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? FileAccountStatusStore();
    unawaited(_restore());
  }

  @override
  void didUpdateWidget(AccountStatusSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountId != widget.accountId ||
        oldWidget.source != widget.source ||
        oldWidget.store != widget.store) {
      if (oldWidget.store != widget.store) {
        _store = widget.store ?? FileAccountStatusStore();
      }
      _options = LocalAccountStatusSource.options;
      _selected = _options.first.id;
      _loading = true;
      _saving = false;
      unawaited(_restore());
    }
  }

  bool _current(int generation) => mounted && generation == _generation;

  Future<void> _restore() async {
    final generation = ++_generation;
    final accountId = widget.accountId, source = widget.source, store = _store;
    var options = LocalAccountStatusSource.options;
    try {
      final loaded = await source.load();
      if (loaded.isNotEmpty &&
          loaded.map((option) => option.id).toSet().length == loaded.length) {
        options = List.unmodifiable(loaded);
      }
    } catch (_) {
      // The bundled choices remain usable if a later remote source is offline.
    }
    String? saved;
    try {
      saved = await store.read(accountId);
    } catch (_) {
      // A missing preference starts with the first choice; writes report errors.
    }
    if (!_current(generation)) return;
    setState(() {
      _options = options;
      _selected = options.any((option) => option.id == saved)
          ? saved!
          : options.first.id;
      _loading = false;
    });
  }

  Future<void> _select(String id) async {
    if (_loading || _saving || id == _selected) return;
    final generation = _generation;
    final accountId = widget.accountId, store = _store;
    setState(() => _saving = true);
    try {
      await store.save(accountId, id);
      if (_current(generation)) setState(() => _selected = id);
    } catch (_) {
      if (_current(generation)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).accountStatusSaveFailed),
          ),
        );
      }
    } finally {
      if (_current(generation)) setState(() => _saving = false);
    }
  }

  IconData _icon(String name) => switch (name) {
    'available' => Icons.check_circle_outline,
    'coffee' => Icons.local_cafe_outlined,
    'one_to_one' => Icons.people_outline,
    'later' => Icons.schedule,
    _ => Icons.info_outline,
  };

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final dropdown = Semantics(
      label: strings.accountStatusLabel,
      child: DropdownButton<String>(
        key: const ValueKey('accountStatusDropdown'),
        value: _selected,
        isExpanded: true,
        itemHeight: null,
        onChanged: _loading || _saving
            ? null
            : (value) {
                if (value != null) unawaited(_select(value));
              },
        items: [
          for (final option in _options)
            DropdownMenuItem(
              value: option.id,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(_icon(option.icon)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        strings.catalog.text(
                          strings.localeName,
                          option.labelKey,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final label = TextPainter(
          text: TextSpan(
            text: strings.accountStatusLabel,
            style: DefaultTextStyle.of(context).style,
          ),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final inline =
            constraints.maxWidth >= label.width + 8 + scaler.scale(180);
        label.dispose();
        return inline
            ? Row(
                children: [
                  Text(strings.accountStatusLabel),
                  const SizedBox(width: 8),
                  Expanded(child: dropdown),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(strings.accountStatusLabel), dropdown],
              );
      },
    );
  }
}
