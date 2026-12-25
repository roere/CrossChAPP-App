import 'package:bni_app/map/device_location.dart';
import 'package:bni_app/members/member_profiles.dart';
import 'package:bni_app/nearby/nearby_api.dart';
import 'package:bni_app/nearby/nearby_clock.dart';

class FakeNearbyClock extends NearbyClock {
  @override
  Object epoch = Object();
  int? value = 100000000000;
  @override
  int? get nowNanos => value;
  void advance(Duration duration) {
    value = value! + duration.inMicroseconds * 1000;
  }

  NearbyDeadline after(int seconds) =>
      NearbyDeadline(epoch, value! + seconds * 1000000000);
}

const nearbyTestId = '11111111111111111111111111111111';
NearbyDeadline fixtureDeadline(NearbyClock clock, int seconds) =>
    NearbyDeadline(clock.epoch, clock.nowNanos! + seconds * 1000000000);
NearbyMember nearbyMember({
  DateTime? now,
  double latitude = 50.95,
  double longitude = 7.12,
  String id = nearbyTestId,
  String chapterId = '67890',
  String chapterName = 'Anderes Chapter',
  NearbyClock? clock,
  double accuracy = 20,
  String? availabilityStatus,
}) {
  final time = now ?? DateTime.now().toUtc();
  return NearbyMember(
    id: id,
    name: 'Nähe Beispiel',
    chapterId: chapterId,
    chapterName: chapterName,
    latitude: latitude,
    longitude: longitude,
    accuracy: accuracy,
    availabilityStatus: availabilityStatus,
    observedAt: time,
    expiresAt: time.add(const Duration(seconds: 120)),
    expiry: fixtureDeadline(clock ?? NearbyClock.system, 120),
  );
}

class FixtureNearbyApi implements NearbyApi {
  FixtureNearbyApi({NearbyClock? clock}) : clock = clock ?? NearbyClock.system;
  final NearbyClock clock;
  int searches = 0,
      publications = 0,
      hides = 0,
      profiles = 0,
      version = 0,
      controls = 0;
  bool active = false;
  List<bool> activations = [];
  List<NearbyMember> results = [];
  NearbyFailure? failure, hideFailure, publishFailure;
  Future<NearbySearch> Function()? pendingSearch;
  Future<NearbyPresence> Function()? pendingPublish;
  Future<NearbyDetail> Function()? pendingProfile;
  final List<String> profileContexts = [];
  void check() {
    if (failure case final value?) {
      throw NearbyException(value, retryAfter: const Duration(seconds: 60));
    }
  }

  NearbyPresence state() => NearbyPresence(
    control: 'control_$version',
    visible: active,
    owned: active,
    leaseId: active ? 'lease_$version' : null,
    expiresAt: active
        ? DateTime.now().toUtc().add(const Duration(seconds: 120))
        : null,
    expiry: active ? fixtureDeadline(clock, 120) : null,
    canSearch: true,
    canPublish: true,
  );
  @override
  Future<NearbyPresence> presence(String token) async {
    controls++;
    check();
    return state();
  }

  @override
  Future<NearbyPresence> publish(
    String token,
    DevicePosition p, {
    required String control,
    required String? leaseId,
    required bool activate,
  }) async {
    publications++;
    activations.add(activate);
    check();
    if (publishFailure case final f?) throw NearbyException(f);
    if (pendingPublish != null) return pendingPublish!();
    version++;
    active = true;
    return state();
  }

  @override
  Future<NearbyPresence> hide(String token, {required String control}) async {
    hides++;
    if (hideFailure case final value?) throw NearbyException(value);
    active = false;
    version++;
    return state();
  }

  @override
  Future<NearbySearch> search(
    String token,
    DevicePosition p,
    int radius,
  ) async {
    searches++;
    check();
    return pendingSearch != null
        ? pendingSearch!()
        : NearbySearch(
            'search_$searches',
            DateTime.now().toUtc().add(const Duration(seconds: 60)),
            fixtureDeadline(clock, 60),
            results,
          );
  }

  @override
  Future<NearbyDetail> profile(
    String token,
    NearbyMember member, {
    required String searchId,
  }) async {
    profiles++;
    profileContexts.add(searchId);
    check();
    return pendingProfile != null
        ? pendingProfile!()
        : NearbyDetail(
            const MemberProfile(
              id: 'synthetic-nearby-profile',
              name: 'Nähe Beispiel',
              company: 'Erst nach Antippen',
              phone: '+49 000 000',
            ),
            fixtureDeadline(clock, 60),
          );
  }
}
