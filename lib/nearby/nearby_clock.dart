import 'dart:ffi';
import 'dart:io';

/// A process-local epoch and a suspend-aware, synchronous nanosecond clock.
/// Never persist an epoch, request anchor, or deadline.
abstract class NearbyClock {
  static final NearbyClock system = Platform.isIOS || Platform.isMacOS
      ? DarwinContinuousClock()
      : BoottimeClock();
  Object get epoch;
  int? get nowNanos;
}

final class _Timespec extends Struct {
  @Long()
  external int seconds;
  @Long()
  external int nanos;
}

/// Android's elapsedRealtimeNanos and CLOCK_BOOTTIME use the same timebase.
/// Calling libc synchronously also checks expiry during rendering, without
/// extrapolating from a delayed platform message or a suspend-pausing stopwatch.
class BoottimeClock extends NearbyClock {
  BoottimeClock() {
    try {
      final lib = DynamicLibrary.open(
        Platform.isAndroid ? 'libc.so' : 'libc.so.6',
      );
      _read = lib
          .lookupFunction<
            Int32 Function(Int32, Pointer<_Timespec>),
            int Function(int, Pointer<_Timespec>)
          >('clock_gettime');
      _allocate = lib
          .lookupFunction<
            Pointer<Void> Function(IntPtr, IntPtr),
            Pointer<Void> Function(int, int)
          >('calloc');
      _free = lib
          .lookupFunction<
            Void Function(Pointer<Void>),
            void Function(Pointer<Void>)
          >('free');
    } catch (_) {
      _failed = true;
    }
  }
  @override
  final Object epoch = Object();
  late final int Function(int, Pointer<_Timespec>) _read;
  late final Pointer<Void> Function(int, int) _allocate;
  late final void Function(Pointer<Void>) _free;
  bool _failed = false;
  int _last = 0;
  @override
  int? get nowNanos {
    if (_failed) return null;
    final memory = _allocate(1, sizeOf<_Timespec>());
    if (memory == nullptr) return null;
    try {
      final p = memory.cast<_Timespec>();
      if (_read(7 /* CLOCK_BOOTTIME */, p) != 0 ||
          p.ref.seconds < 0 ||
          p.ref.nanos < 0 ||
          p.ref.nanos >= 1000000000) {
        _failed = true;
        return null;
      }
      final now = p.ref.seconds * 1000000000 + p.ref.nanos;
      if (now < _last) {
        _failed = true;
        return null;
      }
      _last = now;
      return now;
    } finally {
      _free(memory);
    }
  }
}

/// Darwin's CLOCK_MONOTONIC_RAW includes sleep, like Android CLOCK_BOOTTIME.
/// The native iOS position bridge uses this exact nanosecond timebase.
class DarwinContinuousClock extends NearbyClock {
  DarwinContinuousClock({int Function()? reader}) {
    if (reader != null) {
      _read = reader;
      return;
    }
    try {
      final read = DynamicLibrary.process()
          .lookupFunction<Uint64 Function(Int32), int Function(int)>(
            'clock_gettime_nsec_np',
          );
      _read = () => read(4 /* Darwin CLOCK_MONOTONIC_RAW */);
    } catch (_) {
      _failed = true;
    }
  }
  @override
  final Object epoch = Object();
  late final int Function() _read;
  bool _failed = false;
  int _last = 0;
  @override
  int? get nowNanos {
    if (_failed) return null;
    final value = _read();
    if (value <= 0 || value < _last) {
      _failed = true;
      return null;
    }
    _last = value;
    return value;
  }
}

class NearbyDeadline {
  const NearbyDeadline(this.epoch, this.nanos);
  final Object epoch;
  final int nanos;
  bool valid(NearbyClock clock) {
    final now = clock.nowNanos;
    return identical(epoch, clock.epoch) && now != null && now < nanos;
  }

  NearbyDeadline earlier(NearbyDeadline other) {
    if (!identical(epoch, other.epoch)) {
      throw const FormatException('inconsistent_clock_epoch');
    }
    return nanos <= other.nanos ? this : other;
  }
}

class NearbyRequestTime {
  NearbyRequestTime(this.clock) : epoch = clock.epoch, started = clock.nowNanos;
  final NearbyClock clock;
  final Object epoch;
  final int? started;
  int? _validated;
  void validate() {
    final end = clock.nowNanos;
    if (started == null ||
        end == null ||
        end < started! ||
        !identical(epoch, clock.epoch)) {
      throw const FormatException('missing_monotonic_anchor');
    }
    _validated = end;
  }

  NearbyDeadline deadline(
    DateTime generated,
    DateTime expires,
    int maximumSeconds,
  ) {
    final end = _validated;
    if (end == null || started == null) {
      throw const FormatException('unvalidated_monotonic_anchor');
    }
    final interval =
        expires.microsecondsSinceEpoch - generated.microsecondsSinceEpoch;
    if (interval > maximumSeconds * 1000000) {
      throw const FormatException('excessive_server_lifetime');
    }
    final remaining = interval - ((end - started! + 999) ~/ 1000);
    if (remaining < -120000000) return NearbyDeadline(epoch, 0);
    // Nonpositive intervals stay expired; never briefly display old data.
    return NearbyDeadline(epoch, end + remaining * 1000);
  }
}
