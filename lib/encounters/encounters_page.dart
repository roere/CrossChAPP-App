import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/translation_catalog.dart';
import '../members/member_directory_widgets.dart';
import '../members/member_profiles.dart';
import '../nearby/contact_import_button.dart';
import 'encounter_controller.dart';

class EncountersPage extends StatefulWidget {
  const EncountersPage({super.key, required this.controller});
  final EncounterController controller;
  @override
  State<EncountersPage> createState() => _EncountersPageState();
}

class _EncountersPageState extends State<EncountersPage> {
  final _scroll = ScrollController();
  bool _positioned = false;
  bool _ackScheduled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.controller.refresh();
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        await widget.controller.markRead(List.of(widget.controller.entries));
      }
    });
  }

  void _bottom([int remaining = 24]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      if (remaining > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _scroll.hasClients &&
              _scroll.position.extentAfter > 1) {
            _bottom(remaining - 1);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final strings = AppLocalizations.of(context);
      final entries = controller.entries;
      final days = <DateTime, List<EncounterEntry>>{};
      for (final entry in entries) {
        final d = entry.metAt.toLocal();
        days.putIfAbsent(DateTime(d.year, d.month, d.day), () => []).add(entry);
      }
      if (!_positioned && entries.isNotEmpty) {
        _positioned = true;
        _bottom();
      }
      if (!_ackScheduled &&
          entries.any((entry) => entry.unread) &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        _ackScheduled = true;
        final visible = List<EncounterEntry>.of(entries);
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
            await controller.markRead(visible);
          }
          _ackScheduled = false;
        });
      }
      return Scaffold(
        appBar: AppBar(title: Text(strings.encountersTitle)),
        body: SafeArea(
          child: !controller.available
              ? Center(child: Text(strings.encountersUnavailable))
              : entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      controller.failed
                          ? strings.encountersLoadFailed
                          : strings.encountersEmpty,
                    ),
                  ),
                )
              : CustomScrollView(
                  key: const ValueKey('encounterTimeline'),
                  controller: _scroll,
                  slivers: [
                    for (final group in days.entries) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Text(
                              _date(context, group.key),
                              key: ValueKey(
                                'encounterDate-${group.key.toIso8601String()}',
                              ),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                        ),
                      ),
                      MemberGridSliver(
                        members: group.value.map((e) => e.card).toList(),
                        onSelected: (member) {
                          final entry = group.value.firstWhere(
                            (e) => e.card.id == member.id,
                          );
                          unawaited(
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => EncounterProfilePage(
                                  controller: controller,
                                  entry: entry,
                                ),
                              ),
                            ),
                          );
                        },
                        loadPhoto: (member) => controller.loadPhoto(
                          group.value.firstWhere((e) => e.card.id == member.id),
                          member,
                        ),
                        canUseMember: (member) => controller.canUse(
                          group.value.firstWhere((e) => e.card.id == member.id),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      );
    },
  );
  String _date(BuildContext context, DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final strings = AppLocalizations.of(context);
    if (day == today) return strings.encountersToday;
    if (day == DateTime(today.year, today.month, today.day - 1)) {
      return strings.encountersYesterday;
    }
    return DateFormat.yMMMEd(translationFormattingLocale(context)).format(day);
  }
}

class EncounterProfilePage extends StatefulWidget {
  const EncounterProfilePage({
    super.key,
    required this.controller,
    required this.entry,
  });
  final EncounterController controller;
  final EncounterEntry entry;
  @override
  State<EncounterProfilePage> createState() => _EncounterProfilePageState();
}

class _EncounterProfilePageState extends State<EncounterProfilePage> {
  late Future<MemberProfile?> _profile = widget.controller.loadProfile(
    widget.entry,
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller,
          e = widget.entry,
          strings = AppLocalizations.of(context);
      return Scaffold(
        appBar: AppBar(
          title: Text(strings.memberDetails),
          actions: [
            IconButton(
              tooltip: strings.refreshMembers,
              onPressed: () => setState(() => _profile = c.loadProfile(e)),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: !c.canUse(e)
              ? Center(child: Text(strings.encountersUnavailable))
              : FutureBuilder<MemberProfile?>(
                  future: _profile,
                  builder: (context, result) {
                    final member = result.data;
                    return MemberProfileDetails(
                      member: member,
                      summary: (
                        id: e.memberId ?? e.key,
                        name: e.name,
                        availabilityStatus: null,
                      ),
                      contextDetails: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(e.chapterName),
                      ),
                      loading: result.connectionState != ConnectionState.done,
                      unavailable:
                          result.connectionState == ConnectionState.done
                          ? Text(strings.encountersProfileUnavailable)
                          : null,
                      loadPhoto: (member) => c.loadPhoto(e, member),
                      loadStatus: member == null
                          ? null
                          : () => c.owner.loadAvailability(member),
                      actionBelowName: true,
                      action: member == null
                          ? null
                          : ContactImportButton(
                              member: member,
                              isAllowed: () => c.canUse(e),
                              loadPhoto: () => c.loadPhoto(e, member),
                            ),
                    );
                  },
                ),
        ),
      );
    },
  );
}

class SubstitutionsPage extends StatelessWidget {
  const SubstitutionsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(AppLocalizations.of(context).substitutionsTitle),
    ),
    body: const SafeArea(child: SizedBox.expand()),
  );
}
