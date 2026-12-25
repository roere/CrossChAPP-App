import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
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
    this.photoRevision,
    this.retainPhotosDuringRefresh = false,
  });
  final List<MemberProfile> members;
  final ValueChanged<MemberProfile> onSelected;
  final MemberPhotoReader loadPhoto;
  final String? photoRevision;
  final bool retainPhotosDuringRefresh;
  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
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
              mainAxisExtent: width + scaler.scale(120) + 32,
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
                            const SizedBox(height: 6),
                            Text(
                              member.category ?? strings.memberCategoryMissing,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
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

class MemberProfileDetails extends StatelessWidget {
  const MemberProfileDetails({
    super.key,
    required this.member,
    required this.loadPhoto,
    this.photoRevision,
    this.action,
    this.retainPhotosDuringRefresh = false,
    this.loadStatus,
  });
  final MemberProfile member;
  final MemberPhotoReader loadPhoto;
  final String? photoRevision;
  final Widget? action;
  final bool retainPhotosDuringRefresh;
  final Future<String?> Function()? loadStatus;
  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              width: 192,
              height: 192,
              child: MemberPhoto(
                key: ValueKey('memberDetailPhoto-${member.id}'),
                url: member.photoUrl,
                bytes: member.photoBytes,
                revision: photoRevision ?? member.updatedAt,
                retainImageDuringRefresh: retainPhotosDuringRefresh,
                bytesLoader: () => loadPhoto(member),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        MemberStatus(
          memberId: member.id,
          value: member.availabilityStatus,
          load: loadStatus,
          leading: SelectableText(
            member.name,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        for (final (label, value) in [
          (strings.memberCompany, member.company),
          (strings.memberCategory, member.category),
          (strings.memberDescription, member.description),
          (strings.memberPhone, member.phone),
          (
            strings.memberAddress,
            member.address.isEmpty ? null : member.address,
          ),
          (strings.memberWebsite, member.website),
          (strings.memberProfileUrl, member.profileUrl),
        ])
          if (value != null) ...[
            const SizedBox(height: 24),
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            SelectableText(value),
          ],
        if (action != null) ...[const SizedBox(height: 24), action!],
      ],
    );
  }
}
