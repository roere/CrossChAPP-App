import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import 'chapter_markers.dart';
import 'chapter_meetings.dart';
import 'device_location.dart';
import 'resizable_map_layout.dart';
import '../nearby/nearby_controller.dart';
import '../nearby/nearby_clusters.dart';
import '../nearby/nearby_widgets.dart';
import '../settings/member_search.dart';
import '../settings/member_search_permissions.dart';

class LocationMap extends StatefulWidget {
  const LocationMap({
    super.key,
    this.location,
    this.nearby,
    this.tileProvider,
    this.chapters = const [],
    this.chapterStatus,
    this.onRetryChapters,
    this.memberSearch,
    this.onOpenChapter,
    this.canOpenChapter,
  });

  final DeviceLocationService? location;
  final NearbyController? nearby;
  final TileProvider? tileProvider;
  final List<ChapterMeeting> chapters;
  final String? chapterStatus;
  final VoidCallback? onRetryChapters;
  final MemberSearchController? memberSearch;
  final ValueChanged<ChapterMeeting>? onOpenChapter;
  final bool Function(ChapterMeeting)? canOpenChapter;

  @override
  State<LocationMap> createState() => _LocationMapState();
}

enum _MeetingPeriod { both, early, late }

enum _MeetingFormat { both, online, offline }

class _LocationMapState extends State<LocationMap> with WidgetsBindingObserver {
  final _map = MapController();
  final _tileResets = StreamController<void>.broadcast();
  late final DeviceLocationService _location;
  late final TileProvider _tiles;
  StreamSubscription<DevicePosition>? _subscription;
  Timer? _ageTimer;
  LocationAccess _access = LocationAccess.unavailable;
  DevicePosition? _position;
  bool _busy = true;
  bool _ready = false;
  bool _follow = true;
  bool _tilesFailed = false;
  bool _stale = false;
  bool _active = true;
  bool _permissionCheckScheduled = false;
  int _generation = 0;
  final Set<int> _weekdays = {1, 2, 3, 4, 5};
  _MeetingPeriod _meetingPeriod = _MeetingPeriod.both;
  _MeetingFormat _meetingFormat = _MeetingFormat.both;

  @override
  void initState() {
    super.initState();
    _location = widget.location ?? AndroidDeviceLocation();
    _tiles =
        widget.tileProvider ??
        NetworkTileProvider(
          cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
            maxCacheSize: 256 * 1024 * 1024,
          ),
        );
    WidgetsBinding.instance.addObserver(this);
    widget.memberSearch?.addListener(_searchChanged);
    unawaited(_connect());
    _ageTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_position case final position?) {
        final stale =
            DateTime.now().difference(position.timestamp) >
            const Duration(minutes: 1);
        if (stale != _stale && mounted) setState(() => _stale = stale);
      }
    });
  }

  Future<void> _connect({bool request = false}) async {
    final generation = ++_generation;
    final previous = _subscription;
    _subscription = null;
    await previous?.cancel();
    if (!mounted || !_active || generation != _generation) return;
    setState(() {
      _busy = true;
      if (_position case final position?) {
        _stale =
            DateTime.now().difference(position.timestamp) >
            const Duration(minutes: 1);
      }
    });
    try {
      final access = await _location.access(request: request);
      if (!mounted || !_active || generation != _generation) return;
      setState(() {
        _access = access;
        _busy = false;
        if (access != LocationAccess.granted) _position = null;
      });
      if (access != LocationAccess.granted) widget.nearby?.updatePosition(null);
      if (access == LocationAccess.granted) {
        _subscription = _location.positions.listen(
          (position) {
            if (!mounted || !_active || generation != _generation) return;
            final first = _position == null;
            setState(() {
              _position = position;
              _stale =
                  DateTime.now().difference(position.timestamp) >
                  const Duration(minutes: 1);
            });
            widget.nearby?.updatePosition(position);
            if (_ready && _follow && !_stale) {
              _map.move(
                LatLng(position.latitude, position.longitude),
                first ? 16 : _map.camera.zoom,
              );
            }
          },
          onError: (Object error) {
            if (!mounted || !_active || generation != _generation) return;
            final access = error is PlatformException
                ? LocationAccess.values.firstWhere(
                    (value) => value.name == error.code,
                    orElse: () => LocationAccess.unavailable,
                  )
                : LocationAccess.unavailable;
            setState(() {
              _access = access;
              _position = null;
            });
            widget.nearby?.updatePosition(null);
            unawaited(_subscription?.cancel());
            _subscription = null;
          },
        );
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _access = LocationAccess.unavailable;
          _position = null;
        });
      }
    }
  }

  void _searchChanged() {
    if (mounted) _schedulePermissionCheck();
    if (mounted &&
        _active &&
        !_busy &&
        _subscription == null &&
        widget.memberSearch?.authenticated == true &&
        widget.memberSearch?.choices.any == true) {
      // Saving may have granted Android location permission while this map
      // stayed mounted beneath the settings route. Recheck without a prompt.
      unawaited(_connect());
    }
  }

  void _schedulePermissionCheck() {
    if (_permissionCheckScheduled || !_active) return;
    _permissionCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _permissionCheckScheduled = false;
      if (!mounted || !_active || ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      try {
        await widget.memberSearch?.mapOpened();
      } catch (_) {
        // A failed request never prevents the map or independent channels working.
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _active = true;
      unawaited(_connect());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _active = false;
      _generation++;
      unawaited(_subscription?.cancel());
      _subscription = null;
    }
  }

  Future<void> _locate() async {
    _follow = true;
    if (_position case final position? when !_stale) {
      if (_ready) {
        _map.move(LatLng(position.latitude, position.longitude), 16);
      }
      return;
    }
    if (_access == LocationAccess.disabled ||
        _access == LocationAccess.deniedForever) {
      await _openExternal(
        () => _location.openSettings(
          appSettings: _access == LocationAccess.deniedForever,
        ),
      );
    } else {
      await _connect(request: true);
    }
  }

  Future<void> _openExternal(Future<bool> Function() action) async {
    var opened = false;
    try {
      opened = await action();
    } catch (_) {
      // The explanatory message remains on screen if Android cannot open settings.
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).mapOpenFailed)),
      );
    }
  }

  void _tileError() {
    if (_tilesFailed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_tilesFailed) setState(() => _tilesFailed = true);
    });
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    widget.memberSearch?.removeListener(_searchChanged);
    _ageTimer?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_tileResets.close());
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ModalRoute.isCurrentOf(context) != false) _schedulePermissionCheck();
    final strings = AppLocalizations.of(context);
    final weekdayLabels = [
      for (var day = 1; day <= 5; day++) strings.weekdayShort(day),
    ];
    final periodLabels = [
      strings.chapterTimeBoth,
      strings.chapterTimeEarly,
      strings.chapterTimeLate,
    ];
    final periodLabel = periodLabels[_meetingPeriod.index];
    final formatLabel = switch (_meetingFormat) {
      _MeetingFormat.both => strings.chapterFormatBoth,
      _MeetingFormat.online => strings.chapterFormatOnline,
      _MeetingFormat.offline => strings.chapterFormatOffline,
    };
    final compactDayLabels = [
      strings.chapterDaysAll,
      strings.chapterDaysNone,
      ...weekdayLabels,
      for (var count = 2; count < 5; count++)
        strings.chapterDaysSelected(count),
    ];
    final compactDayLabel = switch (_weekdays.length) {
      5 => strings.chapterDaysAll,
      0 => strings.chapterDaysNone,
      1 => weekdayLabels[_weekdays.single - 1],
      final count => strings.chapterDaysSelected(count),
    };
    final chapters = widget.chapters
        .where((chapter) {
          if (_meetingFormat == _MeetingFormat.online && !chapter.isOnline) {
            return false;
          }
          if (_meetingFormat == _MeetingFormat.offline && chapter.isOnline) {
            return false;
          }
          // Retain unknown days only when all available weekdays are selected.
          // Weekend meetings cannot match the Monday-Friday selection.
          if (chapter.weekday == null
              ? _weekdays.length != 5
              : !_weekdays.contains(chapter.weekday)) {
            return false;
          }
          if (_meetingPeriod == _MeetingPeriod.both) return true;
          // meeting_time is the chapter's validated local HH:mm, not UTC or the
          // phone's timezone. Unknown times do not imply either period.
          final hour = int.tryParse(chapter.time?.split(':').first ?? '');
          if (hour == null) return false;
          return (_meetingPeriod == _MeetingPeriod.early) == (hour < 9);
        })
        .toList(growable: false);
    final position = _position;
    final point = position == null
        ? null
        : LatLng(position.latitude, position.longitude);
    final color = _stale ? Colors.grey : Theme.of(context).colorScheme.primary;
    final status = _busy
        ? strings.locationChecking
        : switch (_access) {
            LocationAccess.denied => null,
            LocationAccess.deniedForever => strings.locationPermissionBlocked,
            LocationAccess.disabled => strings.locationDisabled,
            LocationAccess.unavailable => strings.locationUnavailable,
            LocationAccess.granted when position == null =>
              strings.locationWaiting,
            LocationAccess.granted when _stale => strings.locationStale,
            LocationAccess.granted => strings.locationLive,
          };

    return ResizableMapLayout(
      map: Stack(
        children: [
          FlutterMap(
            key: const ValueKey('locationMap'),
            mapController: _map,
            options: MapOptions(
              initialCenter: const LatLng(51.16, 10.45),
              initialZoom: 5.5,
              minZoom: 0,
              maxZoom: 19,
              backgroundColor: const Color(0xFFE9EDE5),
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onPositionChanged: (_, hasGesture) {
                if (hasGesture) _follow = false;
              },
              onMapReady: () {
                _ready = true;
                if (_position case final position? when _follow && !_stale) {
                  _map.move(LatLng(position.latitude, position.longitude), 16);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'de.koenigsforst.bni_app',
                tileProvider: _tiles,
                panBuffer: 0,
                reset: _tileResets.stream,
                errorTileCallback: (_, _, _) => _tileError(),
              ),
              if (point != null) ...[
                CircleLayer(
                  circles: [
                    if (widget.nearby case final nearby?
                        when nearby.authenticated && !_stale)
                      CircleMarker(
                        point: point,
                        radius: nearby.radius.toDouble(),
                        useRadiusInMeter: true,
                        color: const Color(0xFF087F5B).withValues(alpha: .05),
                        borderColor: const Color(0xFF087F5B),
                        borderStrokeWidth: 1,
                      ),
                    CircleMarker(
                      point: point,
                      radius: position!.accuracy,
                      useRadiusInMeter: true,
                      color: color.withValues(alpha: 0.12),
                      borderColor: color.withValues(alpha: 0.4),
                      borderStrokeWidth: 1,
                    ),
                  ],
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: point,
                      width: 44,
                      height: 44,
                      child: Semantics(
                        key: const ValueKey('currentPosition'),
                        label: _stale
                            ? strings.locationStale
                            : strings.currentPosition,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            border: Border.all(color: color, width: 3),
                            boxShadow: const [
                              BoxShadow(blurRadius: 5, color: Colors.black26),
                            ],
                          ),
                          child: Icon(
                            Icons.my_location,
                            color: color,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              // Interactive markers must stay above the painted radius/GPS layers.
              Builder(
                builder: (mapContext) => ChapterMarkers(
                  chapters: chapters,
                  onOpenChapter: widget.onOpenChapter,
                  canOpenChapter: widget.canOpenChapter,
                  otherMarkerPositions: [?point],
                  chapterDirectory: widget.chapters,
                  nearbyGroups: widget.nearby == null
                      ? const []
                      : clusterNearbyMembers(
                          widget.nearby!.members,
                          MapCamera.of(mapContext),
                        ),
                ),
              ),
              if (widget.nearby case final nearby?)
                NearbyMarkers(
                  controller: nearby,
                  onExplore: () => _follow = false,
                ),
            ],
          ),
          Positioned(
            top: 12,
            right: 12,
            child: Card(
              child: Column(
                children: [
                  IconButton(
                    key: const ValueKey('showChapters'),
                    tooltip: strings.showChapters,
                    onPressed: () {
                      _follow = false;
                      final points = chapters
                          .where((c) => c.location?.hasCoordinates == true)
                          .map(
                            (c) => LatLng(
                              c.location!.latitude!,
                              c.location!.longitude!,
                            ),
                          )
                          .toList();
                      if (points.isEmpty) {
                        _map.move(_map.camera.center, 0);
                        return;
                      }
                      _map.fitCamera(
                        CameraFit.bounds(
                          bounds: LatLngBounds.fromPoints(points),
                          padding: const EdgeInsets.all(48),
                          maxZoom: 15,
                        ),
                      );
                    },
                    icon: const Icon(Icons.groups_outlined),
                  ),
                  IconButton(
                    tooltip: strings.mapZoomIn,
                    onPressed: () => _map.move(
                      _map.camera.center,
                      (_map.camera.zoom + 1).clamp(0, 19),
                    ),
                    icon: const Icon(Icons.add),
                  ),
                  IconButton(
                    tooltip: strings.mapZoomOut,
                    onPressed: () => _map.move(
                      _map.camera.center,
                      (_map.camera.zoom - 1).clamp(0, 19),
                    ),
                    icon: const Icon(Icons.remove),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: 4,
            left: 4,
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(4),
              child: TextButton(
                key: const ValueKey('mapAttribution'),
                onPressed: () =>
                    unawaited(_openExternal(_location.openAttribution)),
                child: const Text(
                  '© OpenStreetMap contributors',
                  style: TextStyle(fontSize: 11),
                ),
              ),
            ),
          ),
        ],
      ),
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.chapterStatus case final chapterStatus?) ...[
            Text(chapterStatus, key: const ValueKey('chapterStatus')),
            if (widget.onRetryChapters case final retry?)
              TextButton(onPressed: retry, child: Text(strings.retry)),
            const SizedBox(height: 8),
          ],
          Semantics(
            container: true,
            label: strings.chapterWeekdayFilter,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final theme = Theme.of(context);
                final colors = theme.colorScheme;
                TextPainter measure(String label, {double? maxWidth}) {
                  final text = TextPainter(
                    text: TextSpan(
                      text: label,
                      style: theme.textTheme.labelLarge,
                    ),
                    textScaler: MediaQuery.textScalerOf(context),
                    textDirection: Directionality.of(context),
                  )..layout(maxWidth: maxWidth ?? double.infinity);
                  return text;
                }

                double labelWidth(String label) {
                  final text = measure(label);
                  final width = text.width;
                  text.dispose();
                  return width;
                }

                var shortWidth = 40.0;
                for (final label in [...weekdayLabels, '@']) {
                  shortWidth = math.max(shortWidth, labelWidth(label) + 12);
                }
                // The time label may wrap. Reserve the longest word so the
                // sixth button keeps its width throughout the three states.
                var periodWidth = 64.0;
                for (final label in periodLabels) {
                  for (final word in [
                    ...label.split(' '),
                    label.split(' ').skip(1).join(' '),
                  ]) {
                    periodWidth = math.max(periodWidth, labelWidth(word) + 16);
                  }
                }
                const gap = 1.0;
                final compact =
                    shortWidth * 6 + periodWidth + gap * 6 >
                    constraints.maxWidth;
                var dayCycleWidth = 0.0;
                var onlineWidth = shortWidth;
                if (compact) {
                  dayCycleWidth = math.min(
                    compactDayLabels.fold<double>(
                      40,
                      (width, label) => math.max(width, labelWidth(label) + 12),
                    ),
                    constraints.maxWidth * .4,
                  );
                  onlineWidth = math.min(
                    math.max(40, labelWidth('@') + 12),
                    constraints.maxWidth * .2,
                  );
                  periodWidth =
                      constraints.maxWidth -
                      dayCycleWidth -
                      onlineWidth -
                      gap * 2;
                } else {
                  shortWidth =
                      ((constraints.maxWidth - periodWidth - gap * 6) / 6 * 100)
                          .floor() /
                      100;
                  onlineWidth = shortWidth;
                }
                var height = 48.0;
                for (final label in periodLabels) {
                  final text = measure(label, maxWidth: periodWidth - 12);
                  height = math.max(height, text.height + 8);
                  text.dispose();
                }
                if (compact) {
                  for (final label in compactDayLabels) {
                    final text = measure(label, maxWidth: dayCycleWidth - 12);
                    height = math.max(height, text.height + 8);
                    text.dispose();
                  }
                }

                ButtonStyle style({bool selected = false}) =>
                    TextButton.styleFrom(
                      minimumSize: Size(0, height),
                      shape: const RoundedRectangleBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: selected
                          ? colors.secondaryContainer
                          : colors.surface,
                      foregroundColor: selected
                          ? colors.onSecondaryContainer
                          : colors.onSurface,
                    );
                final radius = BorderRadius.circular(height / 2);
                return DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.outline),
                    borderRadius: radius,
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    child: ColoredBox(
                      color: colors.outline,
                      child: Row(
                        key: const ValueKey('chapterWeekdayFilter'),
                        spacing: gap,
                        children: [
                          if (compact)
                            SizedBox(
                              width: dayCycleWidth,
                              height: height,
                              child: Tooltip(
                                message: strings.chapterDayCycleHint,
                                child: TextButton(
                                  key: const ValueKey('chapterDayCycleFilter'),
                                  style: style(selected: _weekdays.isNotEmpty),
                                  onPressed: () => setState(() {
                                    final current = _weekdays.length == 1
                                        ? _weekdays.single
                                        : 0;
                                    _weekdays
                                      ..clear()
                                      ..addAll(
                                        current == 5
                                            ? {1, 2, 3, 4, 5}
                                            : {current + 1},
                                      );
                                  }),
                                  child: Text(
                                    compactDayLabel,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            )
                          else
                            for (var day = 1; day <= 5; day++)
                              SizedBox(
                                width: shortWidth,
                                height: height,
                                child: MergeSemantics(
                                  child: Semantics(
                                    container: true,
                                    key: ValueKey((
                                      'weekdayFilterSelection',
                                      day,
                                    )),
                                    selected: _weekdays.contains(day),
                                    child: Tooltip(
                                      message: strings.weekdayLong(day),
                                      child: TextButton(
                                        style: style(
                                          selected: _weekdays.contains(day),
                                        ),
                                        onPressed: () => setState(() {
                                          if (!_weekdays.remove(day)) {
                                            _weekdays.add(day);
                                          }
                                        }),
                                        child: Text(
                                          weekdayLabels[day - 1],
                                          key: ValueKey((
                                            'weekdayFilterDay',
                                            day,
                                          )),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          SizedBox(
                            width: periodWidth,
                            height: height,
                            child: Tooltip(
                              message: strings.chapterTimeFilterHint,
                              child: TextButton(
                                key: const ValueKey('chapterTimeFilter'),
                                style: style(
                                  selected:
                                      _meetingPeriod == _MeetingPeriod.both,
                                ),
                                onPressed: () => setState(() {
                                  _meetingPeriod =
                                      _MeetingPeriod
                                          .values[(_meetingPeriod.index + 1) %
                                          _MeetingPeriod.values.length];
                                }),
                                child: Text(
                                  periodLabel,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: onlineWidth,
                            height: height,
                            child: MergeSemantics(
                              child: Semantics(
                                container: true,
                                key: const ValueKey('chapterOnlineFilter'),
                                label: strings.chapterOnlineFilter,
                                value: formatLabel,
                                child: Tooltip(
                                  message: formatLabel,
                                  child: TextButton(
                                    style: style(
                                      selected:
                                          _meetingFormat == _MeetingFormat.both,
                                    ),
                                    onPressed: () => setState(() {
                                      _meetingFormat =
                                          _MeetingFormat.values[(_meetingFormat
                                                      .index +
                                                  1) %
                                              _MeetingFormat.values.length];
                                    }),
                                    child: ExcludeSemantics(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: switch (_meetingFormat) {
                                          _MeetingFormat.both => const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text('@'),
                                              Icon(
                                                Icons.location_on_outlined,
                                                size: 16,
                                              ),
                                            ],
                                          ),
                                          _MeetingFormat.online => const Text(
                                            '@',
                                          ),
                                          _MeetingFormat.offline => const Icon(
                                            Icons.location_on_outlined,
                                          ),
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          if (status != null)
            Semantics(
              liveRegion: true,
              child: Text(status, key: const ValueKey('locationStatus')),
            ),
          if (position != null)
            Text(
              strings.locationDetails(
                position.latitude.toStringAsFixed(5),
                position.longitude.toStringAsFixed(5),
                position.accuracy.ceil(),
              ),
              key: const ValueKey('locationCoordinates'),
            ),
          if (status != null || position != null) const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const ValueKey('locateButton'),
            onPressed: _busy ? null : () => unawaited(_locate()),
            icon: const Icon(Icons.my_location),
            label: Text(
              _access == LocationAccess.disabled
                  ? strings.locationEnable
                  : _access == LocationAccess.deniedForever
                  ? strings.locationSettings
                  : strings.locateMe,
            ),
          ),
          if (widget.memberSearch case final search?)
            MemberSearchPermissionNotice(search: search),
          if (widget.nearby case final nearby?)
            NearbyControls(
              controller: nearby,
              localSearch: widget.memberSearch,
              onRequestLocation: () => unawaited(_locate()),
            ),
          if (_tilesFailed) ...[
            const SizedBox(height: 8),
            Text(strings.mapOffline),
            TextButton(
              onPressed: () {
                setState(() => _tilesFailed = false);
                _tileResets.add(null);
              },
              child: Text(strings.retry),
            ),
          ],
        ],
      ),
    );
  }
}
