import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../nearby/contact_import_button.dart';
import 'member_profiles.dart';
import 'member_photo.dart';
import 'member_status.dart';

typedef MemberPhotoReader = Future<Uint8List?> Function(MemberProfile member);

/// Shared presentation for the own roster and separately authorized Chapters.
class MemberGridSliver extends StatelessWidget {
  const MemberGridSliver({
    super.key,
    required this.members,
    required this.onSelected,
    required this.loadPhoto,
    required this.canUseMember,
    this.photoRevision,
    this.retainPhotosDuringRefresh = false,
  });
  final List<MemberProfile> members;
  final ValueChanged<MemberProfile> onSelected;
  final MemberPhotoReader loadPhoto;
  final bool Function(MemberProfile member) canUseMember;
  final String? photoRevision;
  final bool retainPhotosDuringRefresh;
  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final scaler = MediaQuery.textScalerOf(context);
          final minimum = scaler.scale(14) > 20 ? 260.0 : 150.0;
          final columns = (constraints.crossAxisExtent / minimum).floor().clamp(
            1,
            4,
          );
          final width =
              (constraints.crossAxisExtent - (columns - 1) * 12) / columns;
          return SliverGrid.builder(
            itemCount: members.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: width + scaler.scale(168) + 32 + 56,
            ),
            itemBuilder: (context, index) {
              final member = members[index];
              return Card(
                key: ValueKey('member-${member.id}'),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onSelected(member),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AspectRatio(
                        aspectRatio: 1,
                        child: MemberPhoto(
                          key: ValueKey('memberPhoto-${member.id}'),
                          url: member.photoUrl,
                          bytes: member.photoBytes,
                          revision: photoRevision ?? member.updatedAt,
                          retainImageDuringRefresh: retainPhotosDuringRefresh,
                          bytesLoader: () => loadPhoto(member),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              member.name,
                              style: Theme.of(context).textTheme.titleMedium,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            ContactImportButton(
                              key: ValueKey('memberActions-${member.id}'),
                              member: member,
                              isAllowed: () => canUseMember(member),
                              loadPhoto: () => loadPhoto(member),
                              compact: true,
                            ),
                            if (member.category?.trim().isNotEmpty == true) ...[
                              const SizedBox(height: 6),
                              Text(
                                member.category!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            if (member.email?.trim().isNotEmpty == true) ...[
                              const SizedBox(height: 6),
                              Text(
                                member.email!,
                                key: ValueKey('memberEmail-${member.id}'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// One read-only profile view for Chapter lists and nearby people.
/// [summary] supplies an authorized heading while the full profile is loading.
class MemberProfileDetails extends StatelessWidget {
  const MemberProfileDetails({
    super.key,
    required this.member,
    this.loadPhoto,
    this.photoRevision,
    this.action,
    this.actionBelowName = false,
    this.retainPhotosDuringRefresh = false,
    this.loadStatus,
    this.summary,
    this.contextDetails,
    this.loading = false,
    this.unavailable,
    this.footer,
  }) : assert(member != null || summary != null);
  final MemberProfile? member;
  final MemberPhotoReader? loadPhoto;
  final String? photoRevision;
  final Widget? action;
  final bool actionBelowName;
  final bool retainPhotosDuringRefresh;
  final Future<String?> Function()? loadStatus;
  final ({String id, String name, String? availabilityStatus})? summary;
  final Widget? contextDetails;
  final bool loading;
  final Widget? unavailable;
  final Widget? footer;
  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final profile = member;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (profile != null) ...[
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: 192,
                  height: 192,
                  child: MemberPhoto(
                    key: ValueKey('memberDetailPhoto-${profile.id}'),
                    url: profile.photoUrl,
                    bytes: profile.photoBytes,
                    revision: photoRevision ?? profile.updatedAt,
                    retainImageDuringRefresh: retainPhotosDuringRefresh,
                    bytesLoader: loadPhoto == null
                        ? null
                        : () => loadPhoto!(profile),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
          MemberStatus(
            memberId: profile?.id ?? summary!.id,
            value: profile != null
                ? profile.availabilityStatus
                : summary!.availabilityStatus,
            load: loadStatus,
            leading: SelectableText(
              summary?.name ?? profile!.name,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (profile != null && actionBelowName && action != null) ...[
            const SizedBox(height: 8),
            action!,
          ],
          ?contextDetails,
          if (loading) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (profile != null) ...[
            for (final (label, value) in [
              (strings.memberCompany, profile.company),
              (strings.memberCategory, profile.category),
              (strings.memberDescription, profile.description),
              (strings.memberPhone, profile.phone),
              (strings.profileFieldsEmail, profile.email),
              (
                strings.memberAddress,
                profile.address.isEmpty ? null : profile.address,
              ),
              (strings.memberWebsite, profile.website),
              (strings.memberProfileUrl, profile.profileUrl),
            ])
              if (value != null && value.trim().isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(label, style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 4),
                SelectableText(value),
              ],
            if (action != null && !actionBelowName) ...[
              const SizedBox(height: 24),
              action!,
            ],
          ] else if (unavailable != null) ...[
            const SizedBox(height: 16),
            unavailable!,
          ],
          if (footer != null) ...[const SizedBox(height: 16), footer!],
        ],
      ),
    );
  }
}
