import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/translation_catalog.dart';
import 'chapter_meetings.dart';
import '../nearby/nearby_clusters.dart';
import 'marker_labels.dart';

export 'marker_labels.dart' show chapterMapName;

/// No inferred positions. A label is admitted only after screen-space checks
/// against every visible chapter pin, other markers and already admitted text.
class ChapterMarkers extends StatelessWidget {
  const ChapterMarkers({
    super.key,
    required this.chapters,
    this.onOpenChapter,
    this.canOpenChapter,
    this.otherMarkerPositions = const [],
    this.nearbyGroups = const [],
    this.chapterDirectory = const [],
  });
  static const labelMinZoom = MapMarkerLabels.minZoom;
  final List<ChapterMeeting> chapters;
  final ValueChanged<ChapterMeeting>? onOpenChapter;
  final bool Function(ChapterMeeting)? canOpenChapter;
  final List<LatLng> otherMarkerPositions;
  final List<NearbyCluster> nearbyGroups;
  final List<ChapterMeeting> chapterDirectory;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    bool canOpen(ChapterMeeting chapter) =>
        onOpenChapter != null && (canOpenChapter?.call(chapter) ?? true);
    void showMeetingDetails(List<ChapterMeeting> chapters) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => ChapterMeetingDetails(chapters: chapters),
      );
    }

    final groups = <(double, double), List<ChapterMeeting>>{};
    final sorted = [...chapters]..sort((a, b) => a.id.compareTo(b.id));
    for (final chapter in sorted) {
      final location = chapter.location;
      if (location == null || !location.hasCoordinates) continue;
      groups
          .putIfAbsent((location.latitude!, location.longitude!), () => [])
          .add(chapter);
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          MapMarkerLabels(
            chapters: chapters,
            nearbyGroups: nearbyGroups,
            otherMarkerPositions: otherMarkerPositions,
            chapterDirectory: chapterDirectory,
          ),
          MarkerLayer(
            markers: [
              for (final entry in groups.entries)
                Marker(
                  point: LatLng(entry.key.$1, entry.key.$2),
                  width: 52,
                  height: 52,
                  alignment: Alignment.topCenter,
                  child: IconButton(
                    key: ValueKey(('chapterMarker', entry.key)),
                    padding: EdgeInsets.zero,
                    alignment: Alignment.bottomCenter,
                    tooltip: entry.value.length == 1
                        ? strings.chapterMarker(entry.value.single.name)
                        : strings.chaptersAtLocation(entry.value.length),
                    onPressed: () {
                      final open = onOpenChapter;
                      if (entry.value.length == 1 &&
                          canOpen(entry.value.single)) {
                        open!(entry.value.single);
                        return;
                      }
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        showDragHandle: true,
                        builder: (sheetContext) => !entry.value.any(canOpen)
                            ? ChapterMeetingDetails(chapters: entry.value)
                            : SafeArea(
                                child: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (final chapter in entry.value)
                                        ListTile(
                                          title: Text(chapter.name),
                                          trailing: const Icon(
                                            Icons.chevron_right,
                                          ),
                                          onTap: () {
                                            Navigator.of(sheetContext).pop();
                                            if (canOpen(chapter)) {
                                              open!(chapter);
                                            } else {
                                              showMeetingDetails([chapter]);
                                            }
                                          },
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                      );
                    },
                    icon: Badge(
                      isLabelVisible: entry.value.length > 1,
                      label: Text('${entry.value.length}'),
                      child: ChapterPin(
                        online: entry.value.every(
                          (chapter) => chapter.isOnline,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Retains the teardrop pin, replacing only its round opening for online meetings.
class ChapterPin extends StatelessWidget {
  const ChapterPin({super.key, this.online = false});
  static const fillColor = Color(0xFFCF1633);
  static const size = Size(36, 44);
  final bool online;
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: size,
    painter: ChapterPinPainter(online: online),
  );
}

class ChapterPinPainter extends CustomPainter {
  const ChapterPinPainter({required this.online});
  final bool online;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 36, size.height / 44);
    final path = Path()
      ..moveTo(18, 42.5)
      ..cubicTo(14, 37, 2, 24, 2, 16)
      ..cubicTo(2, 7.7, 9.2, 1.5, 18, 1.5)
      ..cubicTo(26.8, 1.5, 34, 7.7, 34, 16)
      ..cubicTo(34, 24, 22, 37, 18, 42.5)
      ..close();
    canvas.drawPath(path, Paint()..color = ChapterPin.fillColor);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    final center = Paint()..color = Colors.white;
    if (online) {
      final symbol = TextPainter(
        text: const TextSpan(
          text: '@',
          style: TextStyle(
            color: Colors.white,
            fontFamily: 'Roboto',
            fontSize: 20,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      symbol.paint(
        canvas,
        Offset(18 - symbol.width / 2, 16 - symbol.height / 2),
      );
      symbol.dispose();
    } else {
      canvas.drawCircle(const Offset(18, 16), 5, center);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ChapterPinPainter oldDelegate) =>
      oldDelegate.online != online;
}

class ChapterMeetingDetails extends StatelessWidget {
  const ChapterMeetingDetails({super.key, required this.chapters});
  final List<ChapterMeeting> chapters;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .75,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final chapter in chapters) ...[
              ChapterMeetingInfo(chapter: chapter),
              const SizedBox(height: 24),
            ],
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(strings.close),
            ),
          ],
        ),
      ),
    );
  }
}

/// The same public Chapter information in the map sheet and granted detail page.
class ChapterMeetingInfo extends StatelessWidget {
  const ChapterMeetingInfo({
    super.key,
    required this.chapter,
    this.showName = true,
  });
  final ChapterMeeting chapter;
  final bool showName;
  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final locale = translationFormattingLocale(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showName)
          Text(chapter.name, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        Text(
          strings.chapterMeetingPlace,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        if (chapter.location?.name case final name?) SelectableText(name),
        if (chapter.location?.address case final address?
            when address.isNotEmpty)
          SelectableText(address),
        const SizedBox(height: 12),
        Text(
          [
            if (chapter.weekday case final day?)
              // Fixed reference Monday: translates only the weekday, never
              // invents a concrete meeting date or timezone conversion.
              strings.weekdayLong(day),
            ?chapter.time,
            ?chapter.timezone,
          ].join(' · '),
        ),
        if (!chapter.dataComplete) Text(strings.chapterMeetingIncomplete),
        const SizedBox(height: 8),
        Text(strings.chapterWeeklySchedule),
        if (chapter.cachedAt case final cached?)
          Text(
            strings.chapterCachedAt(
              DateFormat.yMd(locale).add_Hm().format(cached.toLocal()),
            ),
          ),
      ],
    );
  }
}
