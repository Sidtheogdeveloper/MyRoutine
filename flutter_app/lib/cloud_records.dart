import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'models.dart';

const syncedSettings = [
  'profile',
  'favorites',
  'unlocks',
  'questXp',
  'goal',
  'restSeconds',
  'unit',
  'progression',
  'reminders',
  'cardioPreferences',
  'catalog',
  'templateCollections',
];

String syncHash(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

Map<String, Object?> syncRecords(Json data) {
  final records = <String, Object?>{};
  void indexed(String kind, Object? value) {
    if (value is! Map) return;
    for (final entry in value.entries) {
      records['$kind:${entry.key}'] = entry.value;
    }
  }

  void rowsById(String kind, Object? value, Object Function(Json) id) {
    for (final item in rows(value)) {
      records['$kind:${id(item)}'] = item;
    }
  }

  indexed('routine', data['routines']);
  indexed('water', data['water']);
  indexed('unlock', data['unlocks']);
  rowsById('workout', data['workouts'], (x) => x['id'] ?? syncHash(x));
  rowsById('template', data['templates'], (x) => x['id'] ?? syncHash(x));
  rowsById('bodyweight', data['bodyweights'], (x) => syncHash(x));
  for (final claim in data['claims'] as List? ?? []) {
    if (claim is String) records['claim:${syncHash(claim)}'] = claim;
  }
  for (final key in syncedSettings) {
    if (key == 'unlocks' || key == 'questXp') continue;
    if (data[key] != null) records['setting:$key'] = data[key];
  }
  // Retain the old balance that cannot be attributed to known weekly claims.
  final claimed = questClaimXp(data['claims'] as List? ?? []);
  final legacyXp = max(0, integer(data['questXp']) - claimed);
  if (legacyXp > 0) records['setting:legacyXp'] = legacyXp;
  return records;
}

int questClaimXp(Iterable<Object?> claims) {
  var xp = 0;
  for (final claim in claims.toSet()) {
    if (claim is! String) continue;
    final match = RegExp(r'^claim_-?\d+_(showup|sets|volume)$')
        .firstMatch(claim);
    if (match != null) xp += match[1] == 'showup' ? 150 : 100;
  }
  return xp;
}

Json materializeSynced(Json current, Map<String, Object?> records) {
  final result = copyJson(current);
  const collections = {
    'workout': 'workouts',
    'template': 'templates',
    'bodyweight': 'bodyweights',
    'claim': 'claims',
    'routine': 'routines',
    'water': 'water',
    'unlock': 'unlocks',
  };
  const maps = {'routine', 'water', 'unlock'};
  for (final e in collections.entries) {
    result[e.value] = maps.contains(e.key) ? <String, dynamic>{} : <Object?>[];
  }
  result['profile'] = null;
  result.remove('catalog');
  for (final entry in records.entries) {
    final colon = entry.key.indexOf(':');
    final kind = entry.key.substring(0, colon),
        id = entry.key.substring(colon + 1);
    final value = entry.value;
    if (value == null) continue;
    if (kind == 'setting') {
      if (syncedSettings.contains(id)) result[id] = value;
    } else if (maps.contains(kind)) {
      (result[collections[kind]] as Map)[id] = value;
    } else if (collections.containsKey(kind)) {
      (result[collections[kind]] as List).add(value);
    }
  }
  result['questXp'] =
      integer(records['setting:legacyXp']) +
      questClaimXp(result['claims'] as List);
  return result;
}

/// Resolve concurrent writes without discarding edited routines or workouts.
void mergeRemote(
  Map<String, Object?> local,
  String id,
  Object? remote, {
  required bool conflict,
}) {
  final here = local[id];
  if (conflict && here != null && syncHash(here) != syncHash(remote)) {
    if (id.startsWith('unlock:') && remote != null) {
      local[id] = min(integer(here), integer(remote));
      return;
    }
    if (id == 'setting:legacyXp') {
      local[id] = max(integer(here), integer(remote));
      return;
    }
    if (id.startsWith('claim:') || id.startsWith('unlock:')) return;
    if (here is Map &&
        (id.startsWith('routine:') ||
            id.startsWith('workout:') ||
            id.startsWith('template:'))) {
      final copy = Map<String, dynamic>.from(here);
      final digest = syncHash([id, here]);
      final copyId =
          int.parse(digest.substring(0, 13), radix: 16) + 4503599627370496;
      final kind = id.startsWith('workout:') ? 'workout' : 'template';
      copy['id'] = copyId;
      copy['name'] = '${copy['name']} (Conflicting edit)';
      local.putIfAbsent('$kind:$copyId', () => copy);
    }
  }
  if (remote == null) {
    local.remove(id);
  } else {
    local[id] = remote;
  }
}
