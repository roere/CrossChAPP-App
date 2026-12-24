import 'package:flutter/services.dart';

enum LocationAccess { granted, denied, deniedForever, disabled, unavailable }

class DevicePosition {
  const DevicePosition({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.timestamp,
    this.elapsedRealtimeNanos,
  });

  factory DevicePosition.fromMap(Map<Object?, Object?> value) {
    final latitude = value['latitude'];
    final longitude = value['longitude'];
    final accuracy = value['accuracy'];
    final timestamp = value['timestamp'];
    if (latitude is! num ||
        longitude is! num ||
        accuracy is! num ||
        timestamp is! int ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        !accuracy.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180 ||
        accuracy < 0 ||
        timestamp <= 0) {
      throw const FormatException('Invalid device position');
    }
    return DevicePosition(
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
      accuracy: accuracy.toDouble(),
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
      elapsedRealtimeNanos: value['elapsedRealtimeNanos'] is int
          ? value['elapsedRealtimeNanos'] as int
          : null,
    );
  }

  final double latitude;
  final double longitude;
  final double accuracy;
  final DateTime timestamp;
  final int? elapsedRealtimeNanos;
}

abstract interface class DeviceLocationService {
  Future<LocationAccess> access({bool request = false});
  Stream<DevicePosition> get positions;
  Future<bool> openSettings({required bool appSettings});
  Future<bool> openAttribution();
}

class AndroidDeviceLocation implements DeviceLocationService {
  static const _methods = MethodChannel('de.koenigsforst.bni_app/location');
  static const _events = EventChannel('de.koenigsforst.bni_app/positions');

  @override
  Future<LocationAccess> access({bool request = false}) async {
    final status = await _methods.invokeMethod<String>(
      request ? 'requestPermission' : 'status',
    );
    return LocationAccess.values.firstWhere(
      (value) => value.name == status,
      orElse: () => LocationAccess.unavailable,
    );
  }

  @override
  Stream<DevicePosition> get positions => _events.receiveBroadcastStream().map(
    (event) => DevicePosition.fromMap(Map<Object?, Object?>.from(event as Map)),
  );

  @override
  Future<bool> openSettings({required bool appSettings}) async =>
      await _methods.invokeMethod<bool>(
        appSettings ? 'openAppSettings' : 'openLocationSettings',
      ) ??
      false;

  @override
  Future<bool> openAttribution() async =>
      await _methods.invokeMethod<bool>('openAttribution') ?? false;
}
