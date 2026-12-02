import 'dart:math' as math;

import 'models.dart';
import 'ranked_search.dart';

List<Json> workoutSearch(
  List<Json> workouts,
  String query, {
  DateTime? from,
  DateTime? through,
  List<Json> catalog = const [],
}) {
  final search = RankedSearch(query);
  final known = {for (final entry in catalog) entry['id']: entry};
  final matches = <({Json workout, int index, int rank})>[];
  for (final (index, w) in workouts.indexed) {
    final date = DateTime.fromMillisecondsSinceEpoch(integer(w['date']));
    final day = DateTime(date.year, date.month, date.day);
    if (from != null &&
        day.isBefore(DateTime(from.year, from.month, from.day))) {
      continue;
    }
    if (through != null &&
        day.isAfter(DateTime(through.year, through.month, through.day))) {
      continue;
    }
    final details = [
      w['notes'],
      dateKey(date),
      dateLabel(integer(w['date'])),
      if (w['cardio'] case final Json cardio) cardio['activity'],
      for (final entry in rows(w['entries']))
        exerciseSearchText(entry, known[entry['id']]),
    ].whereType<String>().join(' ');
    final rank = search.score('${w['name'] ?? ''}', details);
    if (rank > 0) matches.add((workout: w, index: index, rank: rank));
  }
  matches.sort((a, b) {
    final rank = b.rank.compareTo(a.rank);
    return rank == 0 ? a.index.compareTo(b.index) : rank;
  });
  return matches.map((item) => item.workout).toList();
}

List<Json> cardioSamples(Json cardio) {
  final points = rows(cardio['points']);
  if (points.isEmpty ||
      points.first['elapsedMillis'] is! num ||
      points.first['distanceMeters'] is! num ||
      number(points.first['distanceMeters']) != 0) {
    return [];
  }
  return points
      .where((p) => p['elapsedMillis'] is num && p['distanceMeters'] is num)
      .toList();
}

double _timeAt(List<Json> samples, double distance, {bool start = false}) {
  var lo = 0, hi = samples.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2, d = number(samples[mid]['distanceMeters']);
    if (d < distance || (start && d == distance)) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo == 0) return number(samples.first['elapsedMillis']);
  if (lo == samples.length) return number(samples.last['elapsedMillis']);
  final a = samples[lo - 1], b = samples[lo];
  final span = number(b['distanceMeters']) - number(a['distanceMeters']);
  if (span <= 0) return number(b['elapsedMillis']);
  final ratio = (distance - number(a['distanceMeters'])) / span;
  return number(a['elapsedMillis']) +
      ratio * (number(b['elapsedMillis']) - number(a['elapsedMillis']));
}

/// Interpolated kilometre crossings use recording time, excluding manual pauses.
List<Json> kilometreSplits(Json cardio) {
  final samples = cardioSamples(cardio);
  if (samples.isEmpty) return [];
  final meters = number(cardio['distanceMeters']);
  final result = <Json>[];
  var previous = 0.0;
  for (var km = 1; km <= (meters / 1000).floor(); km++) {
    final crossing = _timeAt(samples, km * 1000.0);
    result.add({
      'km': km,
      'meters': 1000.0,
      'millis': (crossing - previous).round(),
      'complete': true,
    });
    previous = crossing;
  }
  final remaining = meters % 1000;
  if (remaining > 1) {
    result.add({
      'km': result.length + 1,
      'meters': remaining,
      'millis': (number(cardio['elapsedMillis']) - previous).round().clamp(
        0,
        86400000,
      ),
      'complete': false,
    });
  }
  return result;
}

int? fastestFiveK(Json cardio) {
  final samples = cardioSamples(cardio);
  if (samples.length < 2 || number(samples.last['distanceMeters']) < 5000) {
    return null;
  }
  final limit = number(samples.last['distanceMeters']) - 5000;
  final starts = <double>{0, limit};
  for (final p in samples) {
    final d = number(p['distanceMeters']);
    if (d <= limit) starts.add(d);
    if (d >= 5000) starts.add(d - 5000);
  }
  var best = double.infinity;
  for (final start in starts) {
    final elapsed =
        _timeAt(samples, start + 5000) - _timeAt(samples, start, start: true);
    if (elapsed > 0) best = math.min(best, elapsed);
  }
  return best.isFinite ? best.round() : null;
}

List<Json> personalBests(List<Json> workouts) {
  Json? fiveK, ride, plank;
  final reps = <int, Json>{};
  for (final w in workouts) {
    if (w['cardio'] is Map) {
      final c = Map<String, dynamic>.from(w['cardio']);
      if (c['activity'] == 'Running') {
        final value = fastestFiveK(c);
        if (value != null &&
            (fiveK == null || value < integer(fiveK['value']))) {
          fiveK = {
            'title': 'Fastest 5 km',
            'value': value,
            'kind': 'time',
            'workout': w,
          };
        }
      }
      if (c['activity'] == 'Cycling' &&
          number(c['distanceMeters']) > number(ride?['value'])) {
        ride = {
          'title': 'Longest ride',
          'value': c['distanceMeters'],
          'kind': 'distance',
          'workout': w,
        };
      }
    }
    for (final e in rows(w['entries'])) {
      for (final s in rows(e['sets'])) {
        if (s['complete'] == false || s['type'] == 'Warm-up') continue;
        if (loggingMode(e) == 'Timed' &&
            '${e['name']}'.toLowerCase().contains('plank') &&
            number(s['seconds']) > number(plank?['value'])) {
          plank = {
            'title': 'Longest plank',
            'value': s['seconds'],
            'kind': 'seconds',
            'workout': w,
          };
        }
        if (['Strength', 'Bodyweight', 'Assisted'].contains(loggingMode(e)) &&
            integer(s['reps']) > 0) {
          final id = integer(e['id']);
          if (integer(s['reps']) > integer(reps[id]?['value'])) {
            reps[id] = {
              'title': 'Most reps · ${e['name']}',
              'value': s['reps'],
              'kind': 'reps',
              'workout': w,
            };
          }
        }
      }
    }
  }
  return [?fiveK, ?ride, ?plank, ...reps.values];
}

void validateTrainingSettings(Json data) {
  if (data['reminders'] != null) {
    if (data['reminders'] is! List || (data['reminders'] as List).length > 7) {
      throw const FormatException('Invalid reminders.');
    }
    final days = <int>{};
    for (final raw in data['reminders'] as List) {
      if (raw is! Map ||
          raw['day'] is! int ||
          raw['hour'] is! int ||
          raw['minute'] is! int ||
          raw['enabled'] is! bool ||
          integer(raw['day']) < 1 ||
          integer(raw['day']) > 7 ||
          !days.add(integer(raw['day'])) ||
          integer(raw['hour']) < 0 ||
          integer(raw['hour']) > 23 ||
          integer(raw['minute']) < 0 ||
          integer(raw['minute']) > 59) {
        throw const FormatException('Invalid reminder time.');
      }
    }
  }
  if (data['cardioPreferences'] != null) {
    validateCardioPreferences(data['cardioPreferences']);
  }
}

void validateCardioPreferences(dynamic raw) {
  if (raw is! Map) throw const FormatException('Invalid cardio preferences.');
  for (final key in ['goalMeters', 'goalSeconds']) {
    final n = raw[key] ?? 0;
    if (n is! num ||
        !n.isFinite ||
        n < 0 ||
        n > (key == 'goalMeters' ? 1000000 : 86400)) {
      throw const FormatException('Invalid cardio goal.');
    }
  }
  if (raw['audioCues'] != null && raw['audioCues'] is! bool) {
    throw const FormatException('Invalid audio preference.');
  }
  if (raw['autoPause'] != null && raw['autoPause'] is! bool) {
    throw const FormatException('Invalid auto-pause preference.');
  }
}
