import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'appbase_api.dart';

class ProfileFailureMessage extends StatelessWidget {
  const ProfileFailureMessage(this.failure, {super.key});
  final ProfileFailure failure;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return Semantics(
      liveRegion: true,
      child: Text(switch (failure) {
        ProfileFailure.credentials => strings.loginInvalid,
        ProfileFailure.disabled => strings.loginDisabled,
        ProfileFailure.unverified => strings.loginUnverified,
        ProfileFailure.expired => strings.sessionExpired,
        ProfileFailure.forbidden => strings.membersForbidden,
        ProfileFailure.unavailable => strings.membersUnavailable,
        ProfileFailure.rateLimited => strings.membersRateLimited,
        ProfileFailure.network => strings.membersNetworkFailed,
        ProfileFailure.invalidResponse => strings.membersInvalidResponse,
        ProfileFailure.logout => strings.logoutFailed,
        ProfileFailure.resetRequired => strings.membersResetRequired,
        ProfileFailure.chapterSelection => strings.membersChapterSelection,
        ProfileFailure.storage => strings.membersStorageFailed,
        ProfileFailure.replacementExpired => strings.replacementExpired,
        ProfileFailure.replacementChanged => strings.replacementChanged,
      }, key: const ValueKey('profileError')),
    );
  }
}
