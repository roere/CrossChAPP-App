import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'nearby_api.dart';

/// A count represents these actual positions; individual pins never move.
class NearbyCluster {
  NearbyCluster(this.members, this.point);
  final List<NearbyMember> members;
  final LatLng point;
  String get id => members.first.id;
}

/// Connected neighbours in screen pixels. The spatial grid avoids comparing
/// every pair during map gestures. Sorting makes grouping independent of API order.
List<NearbyCluster> clusterNearbyMembers(
  List<NearbyMember> members,
  MapCamera camera, {
  double radius = 52,
}) {
  if (members.isEmpty) return const [];
  final sorted = [...members]..sort((a, b) => a.id.compareTo(b.id));
  final world = camera.getWorldWidthAtZoom();
  final points = sorted
      .map((m) => camera.projectAtZoom(LatLng(m.latitude, m.longitude)))
      .toList();
  // Neighbours across the date line belong together, including while panning.
  final origin = points.first.dx;
  if (world > 0) {
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      points[i] = p.translate(-((p.dx - origin) / world).round() * world, 0);
    }
  }
  final parents = List.generate(sorted.length, (i) => i);
  int root(int i) {
    while (parents[i] != i) {
      parents[i] = parents[parents[i]];
      i = parents[i];
    }
    return i;
  }

  final grid = <(int, int), List<int>>{};
  final atPosition = <(double, double), int>{};
  for (var i = 0; i < points.length; i++) {
    final member = sorted[i];
    final key = (member.latitude, member.longitude);
    final representative = atPosition[key];
    if (representative != null) {
      parents[i] = root(representative);
      continue;
    }
    atPosition[key] = i;
    final p = points[i],
        x = (p.dx / radius).floor(),
        y = (p.dy / radius).floor();
    for (var dx = -1; dx <= 1; dx++) {
      for (var dy = -1; dy <= 1; dy++) {
        for (final j in grid[(x + dx, y + dy)] ?? const <int>[]) {
          if ((p - points[j]).distanceSquared <= radius * radius) {
            parents[root(i)] = root(j);
          }
        }
      }
    }
    grid.putIfAbsent((x, y), () => []).add(i);
  }
  final groups = <int, List<int>>{};
  for (var i = 0; i < sorted.length; i++) {
    groups.putIfAbsent(root(i), () => []).add(i);
  }
  LatLng groupPoint(List<int> indices) {
    final mean =
        indices.map((i) => points[i]).reduce((a, b) => a + b) /
        indices.length.toDouble();
    return camera.unprojectAtZoom(
      world > 0 ? mean.translate((mean.dx % world) - mean.dx, 0) : mean,
    );
  }

  return [
    for (final indices in groups.values)
      NearbyCluster(
        List.unmodifiable(indices.map((i) => sorted[i])),
        indices.length == 1
            ? LatLng(
                sorted[indices.single].latitude,
                sorted[indices.single].longitude,
              )
            : groupPoint(indices),
      ),
  ];
}

/// Zoom straight to the first level that separates this group. A crowded venue
/// that cannot separate at the maximum zoom opens a list instead.
double? nearbyClusterExpansionZoom(NearbyCluster cluster, MapCamera camera) {
  final first = cluster.members.first;
  if (cluster.members.every(
    (m) => m.latitude == first.latitude && m.longitude == first.longitude,
  )) {
    return null;
  }
  final maxZoom = camera.maxZoom ?? 19;
  var zoom = math.min(camera.zoom.floorToDouble() + 1, maxZoom);
  while (zoom > camera.zoom) {
    if (clusterNearbyMembers(
          cluster.members,
          camera.withPosition(zoom: zoom),
        ).length >
        1) {
      return zoom;
    }
    if (zoom == maxZoom) break;
    zoom = math.min(zoom + 1, maxZoom);
  }
  return null;
}
