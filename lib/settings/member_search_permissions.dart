import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'member_search.dart';

/// Same permission recovery actions on the map and in search settings.
class MemberSearchPermissionNotice extends StatelessWidget {
  const MemberSearchPermissionNotice({super.key, required this.search});
  final MemberSearchController search;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: search,
    builder: (context, _) {
      if (!search.missingPermissions) return const SizedBox.shrink();
      final s = AppLocalizations.of(context);
      Future<void> act({bool settings = false}) async {
        try {
          if (settings) {
            if (!await search.openPermissionSettings()) {
              throw StateError('settings');
            }
          } else {
            await search.requestPermissions();
          }
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(s.mapOpenFailed)));
          }
        }
      }

      return Wrap(
        key: const ValueKey('memberSearchPermissionNotice'),
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(s.memberSearchStatePermission),
          if (search.canRequestPermissions)
            TextButton.icon(
              key: const ValueKey('requestMemberSearchPermissions'),
              onPressed: search.requestingPermissions || search.saving
                  ? null
                  : () => act(),
              icon: const Icon(Icons.security),
              label: Text(s.retry),
            ),
          if (search.permissionSettingsRequired)
            TextButton.icon(
              key: const ValueKey('memberSearchPermissionSettings'),
              onPressed: search.requestingPermissions || search.saving
                  ? null
                  : () => act(settings: true),
              icon: const Icon(Icons.open_in_new),
              label: Text(s.locationSettings),
            ),
        ],
      );
    },
  );
}
