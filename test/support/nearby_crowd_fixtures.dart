import 'dart:math' as math;

import 'package:bni_app/nearby/nearby_api.dart';
import 'package:bni_app/nearby/nearby_clock.dart';

import 'nearby_fixtures.dart';

/// Synthetic presentation data only; never included in the release entry point.
List<NearbyMember> nearbyCrowd(
  int count, {
  required NearbyClock clock,
  required DateTime now,
  bool samePosition = false,
}) => List.generate(count, (i) {
  final angle = i * 2.3999632297;
  final distance = samePosition ? 0 : 850 * math.sqrt((i + 1) / count);
  return NearbyMember(
    id: i.toRadixString(16).padLeft(32, '0'),
    name: 'Testperson ${(i + 1).toString().padLeft(3, '0')}',
    chapterId: 'test-${i % 4}',
    chapterName: 'Testchapter ${i % 4 + 1}',
    latitude: 50.951 + distance * math.cos(angle) / 111320,
    longitude:
        7.121 +
        distance * math.sin(angle) / (111320 * math.cos(50.95 * math.pi / 180)),
    accuracy: 10,
    observedAt: now,
    expiresAt: now.add(const Duration(seconds: 120)),
    expiry: fixtureDeadline(clock, 120),
  );
});
