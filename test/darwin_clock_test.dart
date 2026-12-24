import 'package:flutter_test/flutter_test.dart';
import 'package:bni_app/nearby/nearby_clock.dart';

void main() {
  test('Darwin continuous clock expires an existing deadline after sleep', () {
    var time = 1000000000;
    final clock = DarwinContinuousClock(reader: () => time);
    final request = NearbyRequestTime(clock)..validate();
    final generated = DateTime.utc(2026, 12, 24);
    final deadline = request.deadline(
      generated,
      generated.add(const Duration(seconds: 60)),
      60,
    );
    expect(deadline.valid(clock), isTrue);
    time += const Duration(minutes: 5).inMicroseconds * 1000;
    expect(deadline.valid(clock), isFalse);
  });

  test('a Darwin clock failure never revives an expired context', () {
    var time = 2000000000;
    final clock = DarwinContinuousClock(reader: () => time);
    final deadline = NearbyDeadline(clock.epoch, 4000000000);
    expect(deadline.valid(clock), isTrue);
    time = 1000000000;
    expect(deadline.valid(clock), isFalse);
    time = 3000000000;
    expect(deadline.valid(clock), isFalse);
  });

  test('Darwin zero time fails closed and epochs cannot cross instances', () {
    final unavailable = DarwinContinuousClock(reader: () => 0);
    expect(unavailable.nowNanos, isNull);
    final first = DarwinContinuousClock(reader: () => 10);
    final second = DarwinContinuousClock(reader: () => 10);
    expect(NearbyDeadline(first.epoch, 100).valid(second), isFalse);
  });
}
