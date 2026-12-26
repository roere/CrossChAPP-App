import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'private_profile.dart';

class PrivateProfileView extends StatelessWidget {
  const PrivateProfileView({super.key, required this.profile});
  final PrivateProfile profile;
  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    String text(String key) => strings.catalog.text(strings.localeName, key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in PrivateProfile.groups)
          if (profile.fields.any((field) => field.group == group)) ...[
            const SizedBox(height: 24),
            Text(
              text('crosschapp.profile.groups.$group'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final field in profile.fields.where(
              (field) => field.group == group,
            ))
              Padding(
                key: ValueKey('privateField-${field.key}'),
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      field.label ?? text(field.labelKey!),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 4),
                    SelectableText(field.value ?? strings.profileNotSet),
                  ],
                ),
              ),
          ],
      ],
    );
  }
}
