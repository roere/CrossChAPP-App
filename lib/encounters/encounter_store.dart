import 'dart:convert';

import 'package:flutter/services.dart';

class EncounterConfig {
  const EncounterConfig({
    this.retentionDays = 10,
    this.absenceMinutes = 10,
    this.maximumPeople = 1000,
  });
  final int retentionDays, absenceMinutes, maximumPeople;
  Map<String, Object> toJson() => {
    'retention_days': retentionDays,
    'repeat_after_absence_minutes': absenceMinutes,
    'maximum_people': maximumPeople,
  };
  factory EncounterConfig.fromJson(Map<String, dynamic> value) {
    int number(String key, int maximum) {
      final n = value[key];
      if (n is! int || n < 1 || n > maximum) {
        throw const FormatException('invalid_encounter_config');
      }
      return n;
    }

    return EncounterConfig(
      retentionDays: number('retention_days', 365),
      absenceMinutes: number('repeat_after_absence_minutes', 1440),
      maximumPeople: number('maximum_people', 2000),
    );
  }
  static Future<EncounterConfig> load() async => EncounterConfig.fromJson(
    jsonDecode(await rootBundle.loadString('assets/config/encounters.json'))
        as Map<String, dynamic>,
  );
}

abstract interface class EncounterStore {
  Future<Map<String, dynamic>> command(
    String account,
    String operation, [
    Map<String, dynamic> values = const {},
  ]);
}

/// Commands are serialized with the existing encrypted, backup-excluded member vault.
class PlatformEncounterStore implements EncounterStore {
  static const channel = MethodChannel('de.koenigsforst.bni_app/members');
  @override
  Future<Map<String, dynamic>> command(
    String account,
    String operation, [
    Map<String, dynamic> values = const {},
  ]) async {
    final raw = await channel.invokeMethod<String>('encounters', {
      'account': account,
      'operation': operation,
      ...values,
    });
    return jsonDecode(raw!) as Map<String, dynamic>;
  }
}

/// Same command contract in a synthetic, explicitly injected test store.
class MemoryEncounterStore implements EncounterStore {
  MemoryEncounterStore({DateTime Function()? clock})
    : clock = clock ?? DateTime.now;
  final DateTime Function() clock;
  Map<String, dynamic> state = {};
  @override
  Future<Map<String, dynamic>> command(
    String account,
    String operation, [
    Map<String, dynamic> values = const {},
  ]) async {
    final now = clock().millisecondsSinceEpoch;
    if (operation == 'clear' &&
        state['account'] != null &&
        state['account'] != account) {
      return jsonDecode(jsonEncode(state)) as Map<String, dynamic>;
    }
    if (state['account'] != account) {
      state = {
        'account': account,
        'enabled': false,
        'entries': <String, dynamic>{},
        ...const EncounterConfig().toJson(),
      };
    }
    final entries = state['entries'] as Map<String, dynamic>;
    if (operation == 'configure') {
      state.addAll(EncounterConfig.fromJson(values).toJson());
      state['enabled'] = values['enabled'] == true;
      if (state['enabled'] != true) entries.clear();
    }
    if (operation == 'clear') {
      entries.clear();
      state['enabled'] = false;
    }
    final cutoff = now - (state['retention_days'] as int) * 86400000;
    entries.removeWhere(
      (_, e) => e['lastSeen'] < cutoff || e['lastSeen'] > now + 10000,
    );
    if (state['enabled'] == true) {
      if (operation == 'observe') {
        for (final row in values['people'] as List) {
          final id = row['memberId'] as String?,
              peer = row['peerId'] as String?;
          if (id == null && peer == null) continue;
          final key = id == null ? 'peer:$peer' : 'member:$id';
          final oldKey = entries.keys
              .where(
                (k) =>
                    entries[k]['memberId'] == id && id != null ||
                    entries[k]['peerId'] == peer && peer != null,
              )
              .firstOrNull;
          final old = oldKey == null
              ? null
              : entries.remove(oldKey) as Map<String, dynamic>;
          final repeat =
              old == null ||
              now - (old['lastSeen'] as int) >=
                  (state['repeat_after_absence_minutes'] as int) * 60000;
          entries[key] = {
            ...?old,
            ...Map<String, dynamic>.from(row as Map),
            'key': key,
            'metAt': repeat ? now : old['metAt'],
            'lastSeen': repeat || now - (old['lastSeen'] as int) >= 30000
                ? now
                : old['lastSeen'],
            'seenAt': old?['seenAt'] ?? 0,
          };
        }
      } else if (operation == 'ack') {
        for (final row in values['entries'] as List) {
          final e = entries[row['key']];
          if (e != null && e['metAt'] == row['metAt']) {
            e['seenAt'] = row['metAt'];
          }
        }
      } else if (operation == 'profile') {
        final e = entries[values['key']];
        if (e != null &&
            values['profile'] != null &&
            (values['profile'] as Map)['id'] == e['memberId']) {
          e['profile'] = values['profile'];
        }
      } else if (operation == 'forgetProfile') {
        entries[values['key']]?.remove('profile');
      }
    }
    while (entries.length > (state['maximum_people'] as int)) {
      final oldest = entries.keys.reduce(
        (a, b) => entries[a]['lastSeen'] < entries[b]['lastSeen'] ? a : b,
      );
      entries.remove(oldest);
    }
    return jsonDecode(jsonEncode(state)) as Map<String, dynamic>;
  }
}
