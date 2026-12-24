import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'app_updates.dart';

class UpdateNotice extends StatelessWidget {
  const UpdateNotice({
    super.key,
    required this.update,
    required this.onDownload,
    required this.onLater,
  });

  final AvailableUpdate update;
  final VoidCallback onDownload;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return Container(
      key: const ValueKey('updateNotice'),
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF5F6),
        border: Border.all(color: const Color(0xFFE9DADF)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              strings.updateAvailable(update.versionName),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              TextButton(onPressed: onLater, child: Text(strings.updateLater)),
              TextButton.icon(
                onPressed: onDownload,
                icon: const Icon(Icons.download_outlined, size: 20),
                label: Text(strings.updateDownload),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
