import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../nearby/contact_export_data.dart';
import '../nearby/contact_import_button.dart';
import 'member_directory_widgets.dart' show MemberPhotoReader;
import 'member_profiles.dart';

class ChapterContactExport extends StatefulWidget {
  const ChapterContactExport({
    super.key,
    required this.chapterName,
    required this.members,
    required this.isAllowed,
    required this.loadPhoto,
  });
  final String chapterName;
  final List<MemberProfile> members;
  final bool Function() isAllowed;
  final MemberPhotoReader loadPhoto;
  @override
  State<ChapterContactExport> createState() => _ChapterContactExportState();
}

class _ChapterContactExportState extends State<ChapterContactExport> {
  bool _busy = false;
  Future<void> _export(String mode) async {
    if (_busy || widget.members.isEmpty || !widget.isAllowed()) return;
    final chapter = widget.chapterName,
        members = List<MemberProfile>.of(widget.members);
    final allowed = widget.isAllowed, loadPhoto = widget.loadPhoto;
    final strings = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      if (members.length > 2000) throw StateError('chapter_size');
      final contacts = <Map<String, Object?>>[];
      var photoBytes = 0;
      for (final member in members) {
        if (!mounted || !allowed()) return;
        var photo = member.photoBytes;
        if (photo == null && member.photoUrl != null) {
          try {
            photo = await loadPhoto(member);
          } catch (_) {
            /* Preserve text without a failed image. */
          }
        }
        photoBytes += photo?.length ?? 0;
        if (photoBytes > 16 * 1024 * 1024) throw StateError('chapter_size');
        contacts.add(releasedContactData(member, strings, photo: photo));
      }
      if (!mounted || !allowed()) return;
      final result = await ContactImportButton.channel.invokeMethod<String>(
        'exportChapter',
        {'chapterName': chapter, 'mode': mode, 'contacts': contacts},
      );
      if (result != 'opened' && result != 'saved' && result != 'cancelled') {
        throw StateError('chapter_export');
      }
    } catch (_) {
      if (mounted && allowed()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.chapterContactsExportFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return PopupMenuButton<String>(
      key: const ValueKey('exportChapterContacts'),
      tooltip: strings.chapterContactsExport,
      enabled: !_busy && widget.members.isNotEmpty,
      icon: _busy
          ? const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.file_download_outlined),
      onSelected: _export,
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'import',
          child: Text(strings.chapterContactsImport),
        ),
        PopupMenuItem(value: 'save', child: Text(strings.chapterContactsSave)),
      ],
    );
  }
}
