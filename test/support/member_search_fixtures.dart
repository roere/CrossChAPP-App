import 'package:bni_app/settings/member_search.dart';

class MemorySearchService implements MemberSearchService, NearbyAlertService {
  final accounts = <String, SearchChoices>{};
  Map<Object?, Object?> state = {
    'foundNotificationsSupported': true,
    'foundNotificationsPermitted': true,
    'foundNotificationMinimumSeconds': 600,
  };
  final alerts = <(String, List<String>)>[];
  @override
  Future<void> foundPeople(String accountId, List<String> people) async {
    alerts.add((accountId, List.of(people)));
  }

  bool unavailable = false;
  int saves = 0, resumes = 0, suspends = 0;
  int currentRadius = 1000;
  @override
  Future<SearchChoices> load(String accountId) async =>
      accounts[accountId] ?? const SearchChoices();
  @override
  Future<void> save(String accountId, SearchChoices choices) async {
    saves++;
    accounts[accountId] = choices;
  }

  @override
  Future<Map<Object?, Object?>> reconcile() async {
    resumes++;
    if (unavailable) throw StateError('interrupted');
    return state;
  }

  @override
  Future<void> suspend() async {
    suspends++;
  }

  @override
  Future<void> radius(int value) async {
    currentRadius = value;
  }
}
