import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../map/chapter_markers.dart';
import '../map/chapter_meetings.dart';
import '../nearby/contact_import_button.dart';
import 'appbase_api.dart';
import 'chapter_directory_controller.dart';
import 'member_directory_widgets.dart';
import 'member_profiles.dart';
import 'profile_failure_message.dart';
import 'chapter_contact_export.dart';

class ChapterDetailPage extends StatefulWidget {
  const ChapterDetailPage({
    super.key,
    required this.chapter,
    required this.controller,
  });
  final ChapterMeeting chapter;
  final ChapterDirectoryController controller;
  @override
  State<ChapterDetailPage> createState() => _ChapterDetailPageState();
}

class _ChapterDetailPageState extends State<ChapterDetailPage> {
  final _search = TextEditingController();
  String? _selected;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.controller.openChapter(widget.chapter.id));
    });
  }

  @override
  void dispose() {
    widget.controller.closeChapter();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final strings = AppLocalizations.of(context);
      final controller = widget.controller;
      final snapshot = controller.chapterId == widget.chapter.id
          ? controller.snapshot?.members
          : null;
      final members =
          snapshot?.members
              .where((member) => member.matches(_search.text))
              .toList(growable: false) ??
          const <MemberProfile>[];
      final selected = snapshot?.members
          .where((member) => member.id == _selected)
          .firstOrNull;
      return PopScope(
        canPop: selected == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && mounted) setState(() => _selected = null);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              selected == null ? widget.chapter.name : strings.memberDetails,
            ),
            leading: selected == null
                ? null
                : BackButton(onPressed: () => setState(() => _selected = null)),
            actions: [
              if (selected == null && snapshot != null)
                ChapterContactExport(
                  chapterName: widget.chapter.name,
                  members: snapshot.members,
                  loadPhoto: controller.loadPhoto,
                  isAllowed: () =>
                      controller.chapterId == widget.chapter.id &&
                      identical(controller.snapshot?.members, snapshot) &&
                      snapshot.members.every(controller.canUseProfile),
                ),
              IconButton(
                key: const ValueKey('refreshChapterMembers'),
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
          body: SafeArea(
            child: selected != null
                ? MemberProfileDetails(
                    member: selected,
                    loadPhoto: controller.loadPhoto,
                    loadStatus: () => controller.loadAvailability(selected),
                    photoRevision: controller.photoRevision,
                    retainPhotosDuringRefresh: true,
                    actionBelowName: true,
                    action: ContactImportButton(
                      member: selected,
                      isAllowed: () => controller.canUseProfile(selected),
                      loadPhoto: () => controller.loadPhoto(selected),
                    ),
                  )
                : CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.all(20),
                        sliver: SliverList.list(
                          children: [
                            ChapterMeetingInfo(
                              chapter: widget.chapter,
                              showName: false,
                            ),
                            const SizedBox(height: 20),
                            Text(
                              strings.chapterMembersTitle,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            if (controller.busy && snapshot == null) ...[
                              const LinearProgressIndicator(),
                              const SizedBox(height: 12),
                              Text(strings.membersLoading),
                            ] else if (snapshot == null) ...[
                              if (controller.error ==
                                      ProfileFailure.forbidden ||
                                  controller.error == null)
                                Text(
                                  strings.chapterMembersNotReleased,
                                  key: const ValueKey(
                                    'chapterMembersUnavailable',
                                  ),
                                )
                              else
                                ProfileFailureMessage(controller.error!),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: () =>
                                    unawaited(controller.refresh()),
                                child: Text(strings.retry),
                              ),
                            ],
                            if (snapshot != null) ...[
                              if (!snapshot.complete ||
                                  snapshot.sourceState == 'partial') ...[
                                Text(strings.membersPartial),
                                const SizedBox(height: 12),
                              ],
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
                          ],
                        ),
                      ),
                      if (snapshot != null)
                        MemberGridSliver(
                          members: members,
                          onSelected: (member) =>
                              setState(() => _selected = member.id),
                          loadPhoto: controller.loadPhoto,
                          canUseMember: controller.canUseProfile,
                          photoRevision: controller.photoRevision,
                          retainPhotosDuringRefresh: true,
                        ),
                    ],
                  ),
          ),
        ),
      );
    },
  );
}
