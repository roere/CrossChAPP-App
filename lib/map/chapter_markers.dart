import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../l10n/translation_catalog.dart';
import 'chapter_meetings.dart';

/// Compact map name; the full official name remains in the details/tooltip.
String chapterMapName(ChapterMeeting chapter) {
  var name = chapter.name
      // Connector display names append BNI (chapter town), which may differ
      // from today's meeting venue. Keep only the actual chapter name here.
      .replaceFirst(
        RegExp(r'\s+BNI\s*\([^()]*\)\s*$', caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(
          r'(?<![\p{L}\p{N}_])BNI(?![\p{L}\p{N}_])',
          unicode: true,
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(RegExp(r'\(\s*\)'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final city = chapter.location?.city?.trim();
  if (city != null &&
      city.isNotEmpty &&
      name.toLowerCase().endsWith('(${city.toLowerCase()})')) {
    name = name.substring(0, name.length - city.length - 2).trim();
  }
  return name.replaceAll(RegExp(r'^[\s|–—-]+|[\s|–—-]+$'), '').trim();
}

/// No inferred positions. A label is admitted only after screen-space checks
/// against every visible chapter pin, other markers and already admitted text.
class ChapterMarkers extends StatelessWidget {
  const ChapterMarkers({
    super.key,
    required this.chapters,
    this.onOpenChapter,
    this.canOpenChapter,
    this.otherMarkerPositions = const [],
  });
  static const labelMinZoom = 13.0;
  final List<ChapterMeeting> chapters;
  final ValueChanged<ChapterMeeting>? onOpenChapter;
  final bool Function(ChapterMeeting)? canOpenChapter;
  final List<LatLng> otherMarkerPositions;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final camera = MapCamera.of(context);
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
    final viewport = Offset.zero & camera.nonRotatedSize;
    Offset screenPoint(LatLng point) {
      final offset = camera.latLngToScreenOffset(point);
      final world = camera.getWorldWidthAtZoom();
      return world > 0
          ? offset.translate(
              -((offset.dx - viewport.center.dx) / world).round() * world,
              0,
            )
          : offset;
    }

    final visible = [
      for (final entry in groups.entries)
        (
          key: entry.key,
          point: LatLng(entry.key.$1, entry.key.$2),
          offset: screenPoint(LatLng(entry.key.$1, entry.key.$2)),
          chapters: entry.value,
        ),
    ].where((g) => viewport.inflate(180).contains(g.offset)).toList();
    final chapterBounds = {
      for (final group in visible)
        group.key: Rect.fromLTWH(
          group.offset.dx - 28,
          group.offset.dy - 60,
          56,
          62,
        ),
    };
    final occupied = <Rect>[
      for (final point in otherMarkerPositions)
        Rect.fromLTWH(
          screenPoint(point).dx - 48,
          screenPoint(point).dy - 80,
          96,
          120,
        ),
    ];
    final labels = <Widget>[];
    if (camera.zoom >= labelMinZoom) {
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final baseStyle = DefaultTextStyle.of(context).style;
      final nameStyle = baseStyle.copyWith(
        color: Colors.black,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      );
      final dayStyle = baseStyle.copyWith(
        color: Colors.black,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        height: 1,
      );
      for (final group in visible) {
        if (group.chapters.length != 1) continue;
        final chapter = group.chapters.single;
        final name = chapterMapName(chapter);
        final day = chapter.weekday;
        final weekday = day == null ? '' : strings.weekdayShort(day);
        final candidates =
            <({String kind, String text, TextStyle style, Rect rect})>[];
        for (final (kind, text, style) in [
          ('chapterWeekday', weekday, dayStyle),
          ('chapterName', name, nameStyle),
        ]) {
          if (text.isEmpty) continue;
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: 180);
          final width = painter.width.ceilToDouble() + 2;
          final height =
              painter.height.ceilToDouble() +
              (kind == 'chapterWeekday' ? 0 : 2);
          final rect = Rect.fromLTWH(
            group.offset.dx - width / 2,
            kind == 'chapterWeekday'
                ? group.offset.dy - ChapterPin.size.height - 2 - height
                : group.offset.dy + 6,
            width,
            height,
          );
          painter.dispose();
          candidates.add((kind: kind, text: text, style: style, rect: rect));
        }
        // The weekday sits 2 px above its own painted pin, rather than above
        // its larger tap target. Keep the larger exclusion area for other pins.
        // Admit the complete available pair together, fully inside the viewport.
        if (candidates.isEmpty ||
            candidates.any(
              (c) =>
                  !viewport.contains(c.rect.topLeft) ||
                  !viewport.contains(c.rect.bottomRight) ||
                  chapterBounds.entries.any(
                    (entry) =>
                        entry.key != group.key &&
                        entry.value.overlaps(c.rect.inflate(4)),
                  ) ||
                  occupied.any((rect) => rect.overlaps(c.rect.inflate(4))),
            )) {
          continue;
        }
        for (final candidate in candidates) {
          occupied.add(candidate.rect.inflate(4));
          labels.add(
            Positioned.fromRect(
              rect: candidate.rect,
              child: Text(
                candidate.text,
                key: ValueKey((candidate.kind, chapter.id)),
                style: candidate.style,
                textScaler: scaler,
                maxLines: 1,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        }
      }
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(child: Stack(children: labels)),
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
