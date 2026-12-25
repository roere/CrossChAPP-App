import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../nearby/nearby_clusters.dart';
import 'chapter_meetings.dart';

String _withoutBni(String name) => name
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

/// Compact chapter pin name, preserving the existing chapter presentation.
String chapterMapName(ChapterMeeting chapter) {
  var name = _withoutBni(
    chapter.name.replaceFirst(
      RegExp(r'\s+BNI\s*\([^()]*\)\s*$', caseSensitive: false),
      '',
    ),
  );
  final city = chapter.location?.city?.trim();
  if (city != null &&
      city.isNotEmpty &&
      name.toLowerCase().endsWith('(${city.toLowerCase()})')) {
    name = name.substring(0, name.length - city.length - 2).trim();
  }
  return name.replaceAll(RegExp(r'^[\s|–—-]+|[\s|–—-]+$'), '').trim();
}

/// Prefer the canonical chapter town already in its name over today's venue.
/// Without it, only an ID-matched chapter may supply its meeting town.
String nearbyChapterMapName(String name, {ChapterMeeting? chapter}) {
  final label = _withoutBni(chapter?.name ?? name)
      .replaceAll(RegExp(r'^[\s|–—-]+|[\s|–—-]+$'), '')
      .trim();
  if (label.isEmpty || RegExp(r'\([^()]+\)\s*$').hasMatch(label)) return label;
  final city = chapter?.location?.city?.trim();
  return city == null || city.isEmpty ? label : '$label ($city)';
}

/// Discovery currently carries a display name, without loading a full profile.
String nearbyMapFirstName(String name) =>
    name.trim().split(RegExp(r'\s+')).first;

class _LabelPin {
  const _LabelPin({
    required this.id,
    required this.kind,
    required this.offset,
    required this.bounds,
    required this.height,
    required this.above,
    required this.below,
  });
  final String id, kind, above, below;
  final Offset offset;
  final Rect bounds;
  final double height;
}

/// Chapter and person text share the same typography and collision decisions.
/// Labels disappear as a pair; markers keep their exact positions and hit areas.
class MapMarkerLabels extends StatelessWidget {
  const MapMarkerLabels({
    super.key,
    required this.chapters,
    this.nearbyGroups = const [],
    this.otherMarkerPositions = const [],
    this.chapterDirectory = const [],
  });

  static const minZoom = 13.0;
  final List<ChapterMeeting> chapters;
  final List<NearbyCluster> nearbyGroups;
  final List<LatLng> otherMarkerPositions;
  final List<ChapterMeeting> chapterDirectory;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (camera.zoom < minZoom) return const SizedBox.shrink();
    final strings = AppLocalizations.of(context);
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

    final groups = <(double, double), List<ChapterMeeting>>{};
    final sorted = [...chapters]..sort((a, b) => a.id.compareTo(b.id));
    for (final chapter in sorted) {
      final location = chapter.location;
      if (location == null || !location.hasCoordinates) continue;
      groups
          .putIfAbsent((location.latitude!, location.longitude!), () => [])
          .add(chapter);
    }
    final directory = {
      for (final chapter in [...chapters, ...chapterDirectory])
        chapter.id: chapter,
    };
    final pins = <_LabelPin>[];
    for (final group in groups.entries) {
      final offset = screenPoint(LatLng(group.key.$1, group.key.$2));
      if (!viewport.inflate(180).contains(offset)) continue;
      final single = group.value.length == 1 ? group.value.single : null;
      pins.add(
        _LabelPin(
          id: group.value.first.id,
          kind: 'chapter',
          offset: offset,
          bounds: Rect.fromLTWH(offset.dx - 28, offset.dy - 60, 56, 62),
          height: 44,
          above: single?.weekday == null
              ? ''
              : strings.weekdayShort(single!.weekday!),
          below: single == null ? '' : chapterMapName(single),
        ),
      );
    }
    for (final group in nearbyGroups) {
      final offset = screenPoint(group.point);
      if (!viewport.inflate(180).contains(offset)) continue;
      final single = group.members.length == 1 ? group.members.single : null;
      pins.add(
        _LabelPin(
          id: group.id,
          kind: 'person',
          offset: offset,
          bounds: Rect.fromLTWH(offset.dx - 48, offset.dy - 80, 96, 120),
          height: 48,
          above: single == null ? '' : nearbyMapFirstName(single.name),
          below: single == null
              ? ''
              : nearbyChapterMapName(
                  single.chapterName,
                  chapter: directory[single.chapterId],
                ),
        ),
      );
    }
    final otherMarkerBounds = <Rect>[
      for (final point in otherMarkerPositions)
        Rect.fromLTWH(
          screenPoint(point).dx - 48,
          screenPoint(point).dy - 80,
          96,
          120,
        ),
    ];
    final occupied = <Rect>[];
    final scaler = MediaQuery.textScalerOf(context);
    final baseStyle = DefaultTextStyle.of(context).style;
    final belowStyle = baseStyle.copyWith(
      color: Colors.black,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    final aboveStyle = baseStyle.copyWith(
      color: Colors.black,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      height: 1,
    );
    final labels = <Widget>[];
    for (final pin in pins) {
      final candidates =
          <({bool above, String text, TextStyle style, Rect rect})>[];
      for (final (above, text, style) in [
        (true, pin.above, aboveStyle),
        (false, pin.below, belowStyle),
      ]) {
        if (text.isEmpty) continue;
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 180);
        final width = painter.width.ceilToDouble() + 2;
        final height = painter.height.ceilToDouble() + (above ? 0 : 2);
        final rect = Rect.fromLTWH(
          pin.offset.dx - width / 2,
          above ? pin.offset.dy - pin.height - 2 - height : pin.offset.dy + 6,
          width,
          height,
        );
        painter.dispose();
        candidates.add((above: above, text: text, style: style, rect: rect));
      }
      if (candidates.isEmpty ||
          candidates.any(
            (c) =>
                !viewport.contains(c.rect.topLeft) ||
                !viewport.contains(c.rect.bottomRight) ||
                pins.any(
                  (other) =>
                      !identical(pin, other) &&
                      other.bounds.overlaps(c.rect.inflate(4)),
                ) ||
                // Person pins and their captions may overlap our GPS marker.
                (pin.kind != 'person' &&
                    otherMarkerBounds.any(
                      (rect) => rect.overlaps(c.rect.inflate(4)),
                    )) ||
                occupied.any((rect) => rect.overlaps(c.rect.inflate(4))),
          )) {
        continue;
      }
      for (final candidate in candidates) {
        final kind = pin.kind == 'chapter'
            ? candidate.above
                  ? 'chapterWeekday'
                  : 'chapterName'
            : candidate.above
            ? 'personFirstName'
            : 'personChapter';
        occupied.add(candidate.rect.inflate(4));
        labels.add(
          Positioned.fromRect(
            rect: candidate.rect,
            child: Text(
              candidate.text,
              key: ValueKey((kind, pin.id)),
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
    return IgnorePointer(child: Stack(children: labels));
  }
}
