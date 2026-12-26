import 'own_contact_qr.dart';

import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/translation_catalog.dart';
import '../nearby/contact_import_button.dart';
import 'member_profiles.dart';
import 'member_directory_widgets.dart';
import 'members_controller.dart';
import 'profile_failure_message.dart';
import 'chapter_contact_export.dart';

class MembersPage extends StatefulWidget {
  const MembersPage({
    super.key,
    required this.controller,
    required this.onOpenAccount,
  });
  final MembersController controller;
  final VoidCallback onOpenAccount;

  @override
  State<MembersPage> createState() => _MembersPageState();
}

class _MembersPageState extends State<MembersPage> with WidgetsBindingObserver {
  final _search = TextEditingController();
  String? _selected;
  Timer? _refreshTimer;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_sessionChanged);
    _refreshTimer = Timer.periodic(const Duration(minutes: 15), (_) {
      if (_foreground && widget.controller.authenticated) {
        unawaited(_resumeMembers());
      }
    });
    // Revalidate access when returning to the directory instead of reusing a
    // projection from a potentially revoked server session indefinitely.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.controller.restore(loadMembers: false);
      if (mounted && widget.controller.authenticated) {
        unawaited(_resumeMembers());
      }
    });
  }

  void _sessionChanged() {
    if (!widget.controller.authenticated) {
      _selected = null;
      _search.clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && widget.controller.authenticated) {
      unawaited(_resumeMembers());
    }
  }

  Future<void> _resumeMembers() async {
    await widget.controller.validateSession();
    if (mounted && widget.controller.authenticated) {
      await widget.controller.refreshIfDue();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_sessionChanged);
    _refreshTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final strings = AppLocalizations.of(context);
      final controller = widget.controller;
      final members = controller.snapshot?.members;
      final selected = members?.where((m) => m.id == _selected).firstOrNull;
      return PopScope(
        canPop: selected == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && mounted) setState(() => _selected = null);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    selected == null
                        ? strings.myChapter
                        : strings.memberDetails,
                  ),
                ),
                if (controller.authenticated)
                  IconButton(
                    key: const ValueKey('refreshMembers'),
                    tooltip: strings.refreshMembers,
                    onPressed: controller.busy
                        ? null
                        : () {
                            setState(() => _selected = null);
                            unawaited(controller.refresh());
                          },
                    icon: const Icon(Icons.refresh),
                  ),
              ],
            ),
            leading: selected == null
                ? null
                : BackButton(onPressed: () => setState(() => _selected = null)),
            actions: [OwnContactQrAction(controller: controller)],
          ),
          body: SafeArea(
            child: !controller.authenticated
                ? _signInRequired(strings)
                : selected != null
                ? _detail(selected, strings)
                : _directory(strings),
          ),
        ),
      );
    },
  );

  Widget _signInRequired(AppLocalizations strings) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Text(strings.signInInMyAccount),
          if (widget.controller.error case final error?) ...[
            const SizedBox(height: 16),
            ProfileFailureMessage(error),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: widget.onOpenAccount,
            child: Text(strings.myAccount),
          ),
        ],
      ),
    ),
  );

  Widget _directory(AppLocalizations strings) {
    final controller = widget.controller;
    final snapshot = controller.snapshot;
    final ownerToken = controller.session?.token;
    final members =
        snapshot?.members
            .where((m) => m.matches(_search.text))
            .toList(growable: false) ??
        const <MemberProfile>[];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(20),
          sliver: SliverList.list(
            children: [
              Text(strings.signedInAs(controller.name ?? '')),
              if (controller.offline && snapshot != null) ...[
                const SizedBox(height: 12),
                Text(
                  strings.membersOffline,
                  key: const ValueKey('membersOffline'),
                ),
              ],
              if (controller.lastSyncAt case final synced?) ...[
                const SizedBox(height: 8),
                Text(
                  strings.membersLocalSync(
                    DateFormat.yMd(translationFormattingLocale(context))
                        .add_Hm()
                        .format(synced.toLocal()),
                  ),
                ),
              ],
              if (snapshot != null) ...[
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        snapshot.chapterName,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    ChapterContactExport(
                      chapterName: snapshot.chapterName,
                      members: snapshot.members,
                      loadPhoto: controller.loadPhoto,
                      isAllowed: () =>
                          controller.authenticated &&
                          controller.session?.token == ownerToken &&
                          identical(controller.snapshot, snapshot) &&
                          snapshot.members.every(controller.canUseProfile),
                    ),
                  ],
                ),
                if (snapshot.sourceState == 'partial' ||
                    !snapshot.complete) ...[
                  const SizedBox(height: 8),
                  Text(strings.membersPartial),
                ],
                const SizedBox(height: 20),
                TextField(
                  key: const ValueKey('memberSearch'),
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: strings.searchMembers,
                    prefixIcon: const Icon(Icons.search),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Text(strings.memberCount(members.length)),
                if (members.isEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    snapshot.members.isEmpty
                        ? strings.membersEmpty
                        : strings.membersNoMatch,
                  ),
                ],
              ],
              if (controller.busy) ...[
                const SizedBox(height: 24),
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                Text(strings.membersLoading),
              ],
              if (controller.error case final error?) ...[
                const SizedBox(height: 24),
                ProfileFailureMessage(error),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: controller.busy
                      ? null
                      : () => unawaited(controller.refresh()),
                  child: Text(strings.retry),
                ),
              ],
            ],
          ),
        ),
        MemberGridSliver(
          members: members,
          onSelected: (member) => setState(() => _selected = member.id),
          loadPhoto: controller.loadPhoto,
          canUseMember: controller.canUseProfile,
        ),
      ],
    );
  }

  Widget _detail(MemberProfile member, AppLocalizations strings) =>
      MemberProfileDetails(
        member: member,
        loadPhoto: widget.controller.loadPhoto,
        loadStatus: () => widget.controller.loadAvailability(member),
        actionBelowName: true,
        action: ContactImportButton(
          member: member,
          isAllowed: () => widget.controller.canUseProfile(member),
          loadPhoto: () => widget.controller.loadPhoto(member),
        ),
      );
}
