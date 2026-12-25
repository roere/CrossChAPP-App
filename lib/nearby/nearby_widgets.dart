import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../members/member_photo.dart';
import '../members/member_profiles.dart';
import '../members/member_status.dart';
import '../members/member_directory_widgets.dart';
import '../settings/member_search.dart';
import 'nearby_api.dart';
import 'contact_import_button.dart';
import 'nearby_clusters.dart';
import 'nearby_controller.dart';

String nearbyFailureText(AppLocalizations s, NearbyFailure error) =>
    switch (error) {
      NearbyFailure.network => s.membersNetworkFailed,
      NearbyFailure.unavailable => s.nearbyUnavailable,
      NearbyFailure.expired => s.sessionExpired,
      NearbyFailure.forbidden => s.nearbyForbidden,
      NearbyFailure.conflict => s.nearbyConflict,
      NearbyFailure.position => s.nearbyPositionRequired,
      NearbyFailure.inaccurate => s.nearbyInaccurate,
      NearbyFailure.searchExpired => s.nearbyProfileUnavailable,
      NearbyFailure.searchTooLarge => s.nearbySearchTooLarge,
      NearbyFailure.chapterSelection => s.membersChapterSelection,
      NearbyFailure.rateLimited => s.membersRateLimited,
      NearbyFailure.invalidResponse => s.membersInvalidResponse,
      NearbyFailure.profileUnavailable => s.nearbyProfileUnavailable,
    };

class NearbyControls extends StatelessWidget {
  const NearbyControls({
    super.key,
    required this.controller,
    required this.onRequestLocation,
    this.localSearch,
  });
  final NearbyController controller;
  final VoidCallback onRequestLocation;
  final MemberSearchController? localSearch;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, localSearch]),
    builder: (context, _) {
      final s = AppLocalizations.of(context), c = controller;
      final local = nearbyListPeers(c.members, localSearch);
      final memberCount = c.members.length + local.unpositioned.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(s.nearbyRadius),
                  DropdownButton<int>(
                    key: const ValueKey('nearbyRadius'),
                    value: c.radius,
                    onChanged: (value) {
                      if (value != null) c.setRadius(value);
                    },
                    items: [
                      DropdownMenuItem(
                        value: 500,
                        child: Text(s.distanceMetres(500)),
                      ),
                      DropdownMenuItem(
                        value: 1000,
                        child: Text(s.distanceKilometres(1)),
                      ),
                      DropdownMenuItem(
                        value: 5000,
                        child: Text(s.distanceKilometres(5)),
                      ),
                    ],
                  ),
                ],
              ),
              if (c.authenticated &&
                  (c.fresh || memberCount > 0 || local.devices.isNotEmpty))
                TextButton(
                  key: const ValueKey('nearbyMembers'),
                  onPressed: () =>
                      showNearbyMembers(context, c, localSearch: localSearch),
                  child: Text(s.nearbyCount(memberCount)),
                ),
              if (local.devices.isNotEmpty)
                TextButton.icon(
                  key: const ValueKey('localDevices'),
                  onPressed: () =>
                      showNearbyMembers(context, c, localSearch: localSearch),
                  icon: const Icon(Icons.devices),
                  label: Text(s.localDevicesFound(local.devices.length)),
                ),
              if (c.busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ],
      );
    },
  );

  static Future<void> showInformation(
    BuildContext context,
    NearbyController controller, {
    MemberSearchController? localSearch,
  }) => showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = AppLocalizations.of(context), c = controller;
        return AlertDialog(
          scrollable: true,
          title: Text(s.memberSearchSendLocation),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  !c.authenticated
                      ? s.nearbyLoginRequired
                      : c.hidePending
                      ? s.nearbyHidePending
                      : c.inaccurate
                      ? s.nearbyInaccurate
                      : !c.fresh
                      ? s.nearbyPositionRequired
                      : c.visible
                      ? s.nearbyVisible
                      : c.requestedVisible
                      ? s.nearbyVisibilityPending
                      : s.nearbyHidden,
                  key: const ValueKey('nearbyStatus'),
                ),
              ),
              if (c.authenticated) ...[
                const SizedBox(height: 6),
                Text(
                  s.nearbySharingHelp,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (c.error case final error?) ...[
                const SizedBox(height: 8),
                Text(
                  nearbyFailureText(s, error),
                  key: const ValueKey('nearbyError'),
                ),
                TextButton(
                  onPressed: () => unawaited(c.refresh(force: true)),
                  child: Text(s.retry),
                ),
              ],
            ],
          ),
          actions: [
            if (localSearch != null)
              TextButton.icon(
                icon: const Icon(Icons.share_outlined),
                label: Text(s.memberSearchDiagnostics),
                onPressed: () async {
                  try {
                    await localSearch.exportDiagnostics();
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(s.memberSearchDiagnosticsFailed),
                        ),
                      );
                    }
                  }
                },
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(s.close),
            ),
          ],
        );
      },
    ),
  );
}

class NearbyMarkers extends StatelessWidget {
  const NearbyMarkers({super.key, required this.controller, this.onExplore});
  final NearbyController controller;
  final VoidCallback? onExplore;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final camera = MapCamera.of(context);
      final groups = clusterNearbyMembers(controller.members, camera);
      final s = AppLocalizations.of(context);
      return MarkerLayer(
        markers: [
          for (final group in groups)
            Marker(
              point: group.point,
              width: 44,
              height: group.members.length == 1 ? 48 : 44,
              alignment: group.members.length == 1
                  ? Alignment.topCenter
                  : Alignment.center,
              child: Tooltip(
                message: group.members.length == 1
                    ? '${group.members.single.name}\n${group.members.single.chapterName}'
                    : s.nearbyCount(group.members.length),
                child: Semantics(
                  button: true,
                  label: group.members.length == 1
                      ? '${group.members.single.name}, ${group.members.single.chapterName}'
                      : s.nearbyCount(group.members.length),
                  child: InkResponse(
                    key: ValueKey(
                      group.members.length == 1
                          ? 'nearbyMarker-${group.id}'
                          : 'nearbyCluster-${group.id}',
                    ),
                    onTap: () {
                      if (group.members.length == 1) {
                        openNearbyProfile(
                          context,
                          controller,
                          group.members.single,
                        );
                      } else {
                        final zoom = nearbyClusterExpansionZoom(group, camera);
                        if (zoom == null) {
                          unawaited(
                            showNearbyMembers(
                              context,
                              controller,
                              ids: group.members.map((m) => m.id).toSet(),
                            ),
                          );
                        } else {
                          onExplore?.call();
                          MapController.of(context).move(group.point, zoom);
                        }
                      }
                    },
                    child: group.members.length == 1
                        ? _PersonPin(
                            status: group.members.single.availabilityStatus,
                          )
                        : DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF087F5B),
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${group.members.length}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _PersonPin extends StatelessWidget {
  const _PersonPin({this.status});
  final String? status;
  @override
  Widget build(BuildContext context) {
    final option = accountStatusOption(status);
    return Stack(
      children: [
        const Positioned.fill(child: CustomPaint(painter: _PersonPinPainter())),
        Positioned(
          top: 7,
          left: 11,
          width: 22,
          height: 22,
          child: Icon(
            option == null ? Icons.person : accountStatusIcon(option.icon),
            color: Colors.white,
            size: 22,
          ),
        ),
      ],
    );
  }
}

class _PersonPinPainter extends CustomPainter {
  const _PersonPinPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(22, 48)
      ..cubicTo(16, 39, 4, 29, 4, 18)
      ..cubicTo(4, -6, 40, -6, 40, 18)
      ..cubicTo(40, 29, 28, 39, 22, 48)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFF087F5B));
  }

  @override
  bool shouldRepaint(_PersonPinPainter oldDelegate) => false;
}

/// Discovery aliases remain devices until authenticated. Merge verified identities
/// across radio aliases so an unpositioned member appears once in the list too.
List<Map<Object?, Object?>> nearbyLocalPeers(MemberSearchController? search) {
  if (search == null ||
      !search.authenticated ||
      !search.choices.available ||
      !search.choices.local) {
    return const [];
  }
  final merged = <String, Map<Object?, Object?>>{};
  for (final peer in search.peers) {
    final id = peer['id'], channels = peer['channels'];
    if (id is! String ||
        !RegExp(r'^[a-f0-9]{16}$').hasMatch(id) ||
        channels is! List) {
      continue;
    }
    final enabled = channels
        .where((c) => c is String && search.choices.enabled(c))
        .toSet();
    if (enabled.isEmpty) continue;
    final statuses = peer['status'] is Map
        ? Map<Object?, Object?>.from(peer['status'] as Map)
        : <Object?, Object?>{};
    final canonical = _verifiedLocalPeerId({
      ...peer,
      'channels': enabled.toList(),
    });
    final key = canonical != null ? 'member-$canonical' : 'device-$id';
    final old = merged[key];
    if (old == null) {
      merged[key] = {...peer, 'channels': enabled.toList(), 'status': statuses};
    } else {
      old['channels'] = {...old['channels'] as List, ...enabled}.toList();
      final combined = old['status'] as Map<Object?, Object?>;
      statuses.forEach((c, state) {
        if (combined[c] != 'authenticated') combined[c] = state;
      });
    }
  }
  return merged.values.toList()
    ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
}

String? _verifiedLocalPeerId(Map<Object?, Object?> peer) {
  final id = peer['peerId'],
      channels = peer['channels'],
      status = peer['status'];
  return id is String &&
          RegExp(r'^[a-f0-9]{64}$').hasMatch(id) &&
          channels is List &&
          status is Map &&
          channels.any((c) => status[c] == 'authenticated')
      ? id
      : null;
}

/// Share identity-based exclusions between the counter and the open list.
/// Unknown aliases remain devices; never associate them by name or proximity.
({
  List<Map<Object?, Object?>> unpositioned,
  List<Map<Object?, Object?>> devices,
})
nearbyListPeers(
  Iterable<NearbyMember> positioned,
  MemberSearchController? search,
) {
  final mapped = positioned.map((m) => m.peerId).whereType<String>().toSet();
  final peers = nearbyLocalPeers(search);
  final represented = {
    ...mapped,
    ...peers.map(_verifiedLocalPeerId).whereType<String>(),
  };
  final unpositioned = <Map<Object?, Object?>>[];
  final devices = <Map<Object?, Object?>>[];
  for (final peer in peers) {
    final id = _verifiedLocalPeerId(peer);
    if (id == null) {
      if (!represented.contains(peer['peerId'])) devices.add(peer);
    } else if (!mapped.contains(id)) {
      unpositioned.add(peer);
    }
  }
  return (unpositioned: unpositioned, devices: devices);
}

String _localPeerChannelsText(AppLocalizations s, Map<Object?, Object?> peer) =>
    (peer['channels'] as List)
        .map(
          (c) => switch (c) {
            'wifi' => s.localDeviceWifi,
            'bluetooth' => s.localDeviceBluetooth,
            'lan' => s.memberSearchLan,
            'aware' => s.memberSearchAware,
            'google' => s.memberSearchGoogle,
            'mesh' => s.memberSearchMesh,
            _ => '',
          },
        )
        .where((label) => label.isNotEmpty)
        .join(' · ');

String nearbyDistanceLabel(BuildContext context, double distance) {
  final s = AppLocalizations.of(context);
  return distance < 1000
      ? s.nearbyDistanceMeters(distance.round())
      : s.nearbyDistanceKilometers(
          NumberFormat(
            '0.0',
            Localizations.localeOf(context).toLanguageTag(),
          ).format(distance / 1000),
        );
}

Future<void> showNearbyMembers(
  BuildContext context,
  NearbyController controller, {
  Set<String>? ids,
  MemberSearchController? localSearch,
}) async {
  final selected = await showModalBottomSheet<NearbyMember>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => ListenableBuilder(
      listenable: Listenable.merge([controller, localSearch]),
      builder: (context, _) {
        final s = AppLocalizations.of(context);
        final point = controller.position;
        final members =
            controller.members
                .where((m) => ids == null || ids.contains(m.id))
                .toList()
              ..sort((a, b) {
                final distance = point == null
                    ? 0
                    : a.distanceFrom(point).compareTo(b.distanceFrom(point));
                return distance != 0 ? distance : a.id.compareTo(b.id);
              });
        final local = nearbyListPeers(controller.members, localSearch);
        final unpositioned = ids == null ? local.unpositioned : const [];
        final memberCount = members.length + unpositioned.length;
        final peers = local.devices;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .8,
          ),
          child: Column(
            key: const ValueKey('nearbyMembersSheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Text(
                  s.nearbyCount(memberCount),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (memberCount == 0 && peers.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(s.nearbyNoMembers),
                ),
              Flexible(
                child: ListView.builder(
                  key: const ValueKey('nearbyMembersList'),
                  shrinkWrap: true,
                  itemCount:
                      memberCount + (peers.isEmpty ? 0 : peers.length + 1),
                  itemBuilder: (context, index) {
                    if (index < members.length) {
                      final member = members[index];
                      return ListTile(
                        key: ValueKey('nearbyListMember-${member.id}'),
                        leading: const Icon(
                          Icons.person_pin_circle,
                          color: Color(0xFF087F5B),
                        ),
                        title: Text(member.name),
                        subtitle: Text(
                          '${member.chapterName}${point == null ? '' : ' · ${nearbyDistanceLabel(context, member.distanceFrom(point))}'}',
                        ),
                        onTap: () => Navigator.pop(context, member),
                      );
                    }
                    if (index < memberCount) {
                      final peer = unpositioned[index - members.length];
                      return ListTile(
                        key: ValueKey(
                          'nearbyUnpositionedMember-${peer['peerId']}',
                        ),
                        leading: const Icon(
                          Icons.person,
                          color: Color(0xFF087F5B),
                        ),
                        title: Text(peer['name'] as String? ?? ''),
                        subtitle: Text(
                          [
                            if (peer['chapterName'] case final String chapter
                                when chapter.isNotEmpty)
                              chapter,
                            s.nearbyLocationUnavailable,
                            _localPeerChannelsText(s, peer),
                          ].join(' · '),
                        ),
                        onTap: () => openUnpositionedPeer(
                          context,
                          localSearch!,
                          peer['peerId'] as String,
                        ),
                      );
                    }
                    if (index == memberCount) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                        child: Text(s.nearbyLocalDevicesHelp),
                      );
                    }
                    final peer = peers[index - memberCount - 1];
                    return ListTile(
                      key: ValueKey('nearbyLocalPeer-${peer['id']}'),
                      leading: const Icon(Icons.smartphone),
                      title: Text(
                        s.localPeer(
                          (peer['id'] as String).substring(12).toUpperCase(),
                        ),
                      ),
                      subtitle: Text(_localPeerChannelsText(s, peer)),
                    );
                  },
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(s.close),
              ),
            ],
          ),
        );
      },
    ),
  );
  final current = controller.members
      .where((m) => m.id == selected?.id)
      .firstOrNull;
  if (context.mounted && current != null) {
    openNearbyProfile(context, controller, current);
  }
}

void openNearbyProfile(
  BuildContext context,
  NearbyController controller,
  NearbyMember member,
) {
  unawaited(controller.loadProfile(member));
  unawaited(
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final s = AppLocalizations.of(context);
          final current = controller.members
              .where((m) => m.id == member.id)
              .firstOrNull;
          final profile = controller.selectedId == member.id
              ? controller.selectedProfile
              : null;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .8,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    current?.name ?? s.nearbyProfileUnavailable,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  if (current != null) Text(current.chapterName),
                  if (current != null)
                    Text(
                      nearbyDistanceLabel(
                        context,
                        current.distanceFrom(controller.position!),
                      ),
                    ),
                  if (current != null && controller.approximate(current))
                    Text(s.nearbyApproximate),
                  const SizedBox(height: 16),
                  if (controller.profileBusy) const LinearProgressIndicator(),
                  if (profile != null) ...[
                    Center(
                      child: SizedBox(
                        width: 160,
                        height: 160,
                        child: MemberPhoto(
                          key: ValueKey('nearbyProfilePhoto-${member.id}'),
                          url: profile.photoUrl,
                          bytes: profile.photoBytes,
                        ),
                      ),
                    ),
                    for (final (label, value) in [
                      (s.memberCompany, profile.company),
                      (s.memberCategory, profile.category),
                      (s.memberDescription, profile.description),
                      (s.memberPhone, profile.phone),
                      (
                        s.memberAddress,
                        profile.address.isEmpty ? null : profile.address,
                      ),
                      (s.memberWebsite, profile.website),
                      (s.memberProfileUrl, profile.profileUrl),
                    ])
                      if (value != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          label,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        SelectableText(value),
                      ],
                    const SizedBox(height: 24),
                    ContactImportButton(
                      member: profile,
                      isAllowed: () =>
                          identical(controller.selectedProfile, profile),
                    ),
                  ] else if (!controller.profileBusy) ...[
                    Text(
                      nearbyFailureText(
                        s,
                        controller.profileError ??
                            NearbyFailure.profileUnavailable,
                      ),
                    ),
                    if (controller.members.any((m) => m.id == member.id))
                      TextButton(
                        onPressed: () => unawaited(
                          controller.loadProfile(
                            controller.members.firstWhere(
                              (m) => m.id == member.id,
                            ),
                          ),
                        ),
                        child: Text(s.retry),
                      ),
                  ],
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(s.close),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(() => controller.clearSelection()),
  );
}

void openUnpositionedPeer(
  BuildContext context,
  MemberSearchController search,
  String peerId,
) {
  final request = search.loadPeerProfile(peerId);
  unawaited(
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: ListenableBuilder(
          listenable: search,
          builder: (context, _) {
            final allowed =
                search.authenticated &&
                search.peers.any(
                  (p) =>
                      p['peerId'] == peerId &&
                      p['status'] is Map &&
                      (p['status'] as Map).values.contains('authenticated'),
                );
            if (!allowed) {
              return Center(
                child: Text(
                  AppLocalizations.of(context).nearbyProfileUnavailable,
                ),
              );
            }
            return FutureBuilder<MemberProfile>(
              future: request,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final profile = snapshot.data;
                return profile == null
                    ? Center(
                        child: Text(
                          AppLocalizations.of(context).nearbyProfileUnavailable,
                        ),
                      )
                    : MemberProfileDetails(
                        member: profile,
                        loadPhoto: (_) async => null,
                        action: ContactImportButton(
                          member: profile,
                          isAllowed: () =>
                              search.nearbyLocalIdentityAllowed(peerId),
                        ),
                      );
              },
            );
          },
        ),
      ),
    ),
  );
}
