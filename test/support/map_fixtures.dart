import 'dart:async';
import 'dart:convert';

import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/map/chapter_meetings.dart';
import 'package:bni_app/map/public_chapters.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

class FixtureTiles extends TileProvider {
  final image = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    ),
  );

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      image;
}

class FixtureLocation implements DeviceLocationService {
  FixtureLocation() {
    controller = StreamController<DevicePosition>.broadcast(
      onListen: () => listeners++,
      onCancel: () => cancellations++,
    );
  }

  late final StreamController<DevicePosition> controller;
  LocationAccess status = LocationAccess.denied;
  LocationAccess requested = LocationAccess.granted;
  int requests = 0;
  int listeners = 0;
  int cancellations = 0;
  bool? openedAppSettings;
  int attributions = 0;

  @override
  Future<LocationAccess> access({bool request = false}) async {
    if (request) {
      requests++;
      status = requested;
    }
    return status;
  }

  @override
  Stream<DevicePosition> get positions => controller.stream;

  @override
  Future<bool> openSettings({required bool appSettings}) async {
    openedAppSettings = appSettings;
    return true;
  }

  @override
  Future<bool> openAttribution() async {
    attributions++;
    return true;
  }
}

class FixtureChapters implements ChapterSource {
  ChapterMeetingSnapshot result = const ChapterMeetingSnapshot([]);
  ChapterException? failure;
  int reads = 0;

  @override
  Future<ChapterMeetingSnapshot> load() async {
    reads++;
    if (failure case final error?) throw error;
    return result;
  }
}
