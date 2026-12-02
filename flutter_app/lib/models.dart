import 'dart:math';

typedef Json = Map<String, dynamic>;
Json copyJson(Json value) => {
  for (final entry in value.entries)
    entry.key: entry.value is List
        ? (entry.value as List)
              .map((e) => e is Map ? copyJson(Map<String, dynamic>.from(e)) : e)
              .toList()
        : entry.value is Map
        ? copyJson(Map<String, dynamic>.from(entry.value))
        : entry.value,
};
List<Json> rows(dynamic value) => (value as List? ?? [])
    .map((e) => Map<String, dynamic>.from(e as Map))
    .toList();
double number(dynamic value, [double fallback = 0]) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? fallback;
int integer(dynamic value, [int fallback = 0]) =>
    number(value, fallback.toDouble()).toInt();
DateTime weekStart(DateTime time) =>
    DateTime(time.year, time.month, time.day - time.weekday + 1);
String dateKey(DateTime time) =>
    '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
DateTime? parseLegacyDate(String label) {
  final parts = label.trim().split(' '),
      months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
  if (parts.length != 3) return null;
  final day = int.tryParse(parts[0]),
      year = int.tryParse(parts[2]),
      month = months.indexOf(parts[1]) + 1;
  if (day == null || year == null || month == 0 || day < 1 || day > 31) {
    return null;
  }
  final date = DateTime(year, month, day);
  return date.month == month ? date : null;
}

String dateLabel(int milliseconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

String durationLabel(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
double e1rm(double weight, int reps) => weight > 0 && reps > 0 && reps <= 12
    ? (reps == 1 ? weight : weight * (1 + reps / 30))
    : 0;
int sessionXp(int sets) => sets == 0 ? 0 : 100 + min(sets, 40) * 10;
double volume(Json workout) => rows(workout['entries']).fold(
  0,
  (total, e) =>
      total + rows(e['sets']).fold<double>(0, (v, s) => v + setVolume(e, s)),
);
int setCount(Json workout) =>
    rows(workout['entries'])
        .fold(0, (total, e) => total + rows(e['sets']).length);
double met(Json e) {
  final type = '${e['type']}'.toLowerCase(),
      pattern = '${e['pattern']}'.toLowerCase(),
      muscle = '${e['muscle']}'.toLowerCase();
  final advanced = e['difficulty'] == 'Advanced';
  if (['olympic', 'clean', 'snatch', 'crawl', 'carry'].any(pattern.contains) ||
      muscle.contains('full body')) {
    return 7.5;
  }
  if (type == 'compound') {
    if (['squat', 'deadlift', 'hinge'].any(pattern.contains) ||
        ['quads', 'glutes', 'hamstrings'].any(muscle.contains)) {
      return advanced ? 6.5 : 6;
    }
    return advanced
        ? 6
        : e['difficulty'] == 'Intermediate'
        ? 5.5
        : 5;
  }
  if (type == 'isometric' ||
      [
        'abs',
        'core',
        'calves',
        'forearms',
        'grip',
        'neck',
      ].any(muscle.contains)) {
    return 3;
  }
  return 3.5;
}

Json newSet({double weight = 0, int reps = 8, String type = 'Working'}) => {
  'weight': weight,
  'reps': reps,
  'type': type,
  'rpe': 0.0,
  'complete': false,
  'seconds': 0,
  'distance': 0.0,
  'assistance': 0.0,
};

const loggingModes = ['Strength', 'Bodyweight', 'Assisted', 'Timed', 'Cardio'];
String loggingMode(Json entry) => loggingModes.contains(entry['mode'])
    ? entry['mode'] as String
    : entry['type'] == 'Cardio'
    ? 'Cardio'
    : entry['type'] == 'Isometric'
    ? 'Timed'
    : 'Strength';
double effectiveLoad(Json entry, Json set) => switch (loggingMode(entry)) {
  'Bodyweight' => number(entry['bodyweight']) + number(set['weight']),
  'Assisted' => max(
    0,
    number(entry['bodyweight']) +
        number(set['weight']) -
        number(set['assistance']),
  ),
  'Timed' || 'Cardio' => 0,
  _ => number(set['weight']),
};
double setVolume(Json entry, Json set) =>
    effectiveLoad(entry, set) * integer(set['reps']);
double workoutCalories(Json workout, double profileWeight) {
  final count = setCount(workout);
  if (count == 0) return 0;
  final avg =
      rows(workout['entries']).fold<double>(
        0,
        (sum, e) => sum + number(e['met'], met(e)) * rows(e['sets']).length,
      ) /
      count;
  return avg * profileWeight * integer(workout['duration']) / 3600;
}

void validateEntries(
  dynamic raw, {
  bool saved = false,
  bool allowUnrecordedHold = false,
}) {
  if (raw is! List) throw const FormatException('Invalid exercise list.');
  for (final entry in rows(raw)) {
    if (entry['id'] is! num ||
        entry['name'] is! String ||
        entry['sets'] is! List ||
        (entry['mode'] != null && !loggingModes.contains(entry['mode']))) {
      throw const FormatException('Invalid exercise.');
    }
    final mode = loggingMode(entry);
    if (['Bodyweight', 'Assisted'].contains(mode) &&
        (number(entry['bodyweight']) <= 0 ||
            number(entry['bodyweight']) > 500)) {
      throw const FormatException(
        'Enter a valid bodyweight for this movement.',
      );
    }
    for (final s in rows(entry['sets'])) {
      for (final key in ['holdElapsedMillis', 'holdStartedAt']) {
        if (s[key] != null &&
            (s[key] is! num ||
                !number(s[key]).isFinite ||
                number(s[key]) < 0 ||
                number(s[key]) >
                    (key == 'holdElapsedMillis'
                        ? 86400000
                        : 8640000000000000))) {
          throw const FormatException('Invalid hold timer.');
        }
      }
      for (final field in [
        ('weight', 10000.0),
        ('rpe', 10.0),
        ('assistance', 10000.0),
        ('seconds', 86400.0),
        ('distance', 1000.0),
      ]) {
        final value = s[field.$1] ?? 0;
        if (value is! num || !value.isFinite || value < 0 || value > field.$2) {
          throw FormatException('Invalid ${field.$1} in set.');
        }
      }
      if (s['reps'] is! int ||
          integer(s['reps']) < 0 ||
          integer(s['reps']) > 1000 ||
          ![
            'Working',
            'Warm-up',
            'Drop set',
            'Failure',
          ].contains(s['type'] ?? 'Working') ||
          (s['complete'] != null && s['complete'] is! bool)) {
        throw const FormatException('Invalid set values.');
      }
      if (saved || s['complete'] == true) {
        if (mode == 'Timed' &&
            integer(s['seconds']) <= 0 &&
            !(allowUnrecordedHold && number(s['seconds']) == 0)) {
          throw const FormatException(
            'A completed timed hold needs a duration.',
          );
        }
        if (mode == 'Cardio' &&
            number(s['seconds']) <= 0 &&
            number(s['distance']) <= 0) {
          throw const FormatException(
            'A cardio set needs duration or distance.',
          );
        }
        if (['Strength', 'Bodyweight', 'Assisted'].contains(mode) &&
            integer(s['reps']) < 1) {
          throw const FormatException('A completed set needs repetitions.');
        }
      }
    }
    final low = integer(entry['repMin'], 8),
        high = integer(entry['repMax'], 12);
    if (low < 1 ||
        high < low ||
        high > 1000 ||
        number(entry['increment'], 2.5) <= 0 ||
        number(entry['increment'], 2.5) > 100 ||
        integer(entry['restSeconds'], 90) < 1 ||
        integer(entry['restSeconds'], 90) > 3600) {
      throw const FormatException('Invalid exercise targets.');
    }
  }
}

Json? progressionSuggestion(Json planned, List<Json> history) {
  final mode = loggingMode(planned);
  if (mode == 'Timed' || mode == 'Cardio') return null;
  final latest = history
      .expand((w) => rows(w['entries']))
      .where((e) => e['id'] == planned['id'] && loggingMode(e) == mode)
      .firstOrNull;
  if (latest == null) return null;
  final prior = rows(latest['sets'])
      .where((s) => s['type'] != 'Warm-up' && s['complete'] != false)
      .toList();
  if (prior.isEmpty) return null;
  final low = integer(planned['repMin'], 8),
      high = integer(planned['repMax'], 12),
      step = number(planned['increment'], 2.5);
  final ready = prior.every(
    (s) => integer(s['reps']) >= high && number(s['rpe']) <= 9,
  );
  final source = prior.first, result = copyJson(planned);
  final sameLoad = prior.every(
    (s) =>
        number(s['weight']) == number(source['weight']) &&
        number(s['assistance']) == number(source['assistance']),
  );
  if (!sameLoad) return null;
  final increase = ready && (mode == 'Strength' || mode == 'Assisted');
  result['sets'] = List.generate(rows(planned['sets']).length, (i) {
    final original = rows(planned['sets'])[i],
        previous = prior[min(i, prior.length - 1)];
    if (original['type'] == 'Warm-up') return original;
    return {
      ...original,
      'weight':
          number(source['weight']) +
          (increase && mode == 'Strength' ? step : 0),
      'assistance': increase && mode == 'Assisted'
          ? max(0, number(source['assistance']) - step)
          : number(source['assistance']),
      'reps': increase
          ? low
          : (integer(previous['reps']) +
                    (number(previous['rpe']) < 9 || number(previous['rpe']) == 0
                        ? 1
                        : 0))
                .clamp(low, high),
      'complete': false,
    };
  });
  result['suggestion'] = increase
      ? mode == 'Assisted'
            ? 'Reached your range: reduce assistance and restart at $low reps.'
            : 'Reached your range: increase load and restart at $low reps.'
      : 'Keep the load and work within your $low–$high rep range.';
  return result;
}

String setDescription(
  Json entry,
  Json set,
  String Function(double) weight,
) => switch (loggingMode(entry)) {
  'Timed' =>
    integer(set['seconds']) > 0
        ? '${integer(set['seconds'])} sec hold'
        : 'Duration not recorded',
  'Cardio' =>
    '${durationLabel(integer(set['seconds']))} · ${number(set['distance']).toStringAsFixed(2)} km',
  'Assisted' =>
    '${weight(number(set['assistance']))} assistance · ${integer(set['reps'])} reps',
  'Bodyweight' =>
    'Bodyweight + ${weight(number(set['weight']))} · ${integer(set['reps'])} reps',
  _ => '${weight(number(set['weight']))} × ${integer(set['reps'])}',
};

Json? nextSupersetEntry(List<Json> entries, int index, int round) {
  final group = entries[index]['superset'];
  if (group == null || group == '') return null;
  for (var offset = 1; offset < entries.length; offset++) {
    final candidate = entries[(index + offset) % entries.length];
    final sets = rows(candidate['sets']);
    if (candidate['superset'] == group &&
        round < sets.length &&
        sets[round]['complete'] != true) {
      return candidate;
    }
  }
  return null;
}

class TrainingStats {
  final List<Json> workouts;
  final DateTime now;
  final int questXp;
  TrainingStats(this.workouts, {DateTime? now, this.questXp = 0})
    : now = now ?? DateTime.now();
  List<Json> get valid => workouts.where((w) => setCount(w) > 0).toList();
  List<Json> get week => valid
      .where(
        (w) =>
            integer(w['date']) >= weekStart(now).millisecondsSinceEpoch &&
            integer(w['date']) <= now.millisecondsSinceEpoch,
      )
      .toList();
  int get sets => valid.fold(0, (sum, w) => sum + setCount(w));
  int get weeklySets => week.fold(0, (sum, w) => sum + setCount(w));
  double get totalVolume => valid.fold(0, (sum, w) => sum + volume(w));
  double get weeklyVolume => week.fold(0, (sum, w) => sum + volume(w));
  int get xp =>
      questXp + valid.fold<int>(0, (sum, w) => sum + sessionXp(setCount(w)));
  int get level => 1 + xp ~/ 500;
  static const ranks = <(int, String)>[
    (1, 'Rookie'),
    (5, 'Contender'),
    (10, 'Challenger'),
    (15, 'Competitor'),
    (20, 'Elite'),
    (25, 'Veteran'),
    (30, 'Champion'),
    (35, 'Legend'),
    (50, 'Trailblazer'),
    (65, 'Titan'),
    (80, 'Hall of Famer'),
    (100, 'Icon'),
    (125, 'Immortal'),
    (150, 'Vanguard'),
  ];
  String get rank => ranks.lastWhere((tier) => tier.$1 <= level).$2;
  (int, String)? get nextRank =>
      ranks.where((tier) => tier.$1 > level).firstOrNull;
  int get xpToNextLevel => 500 - xp % 500;
  int get streak {
    final weeks = valid
        .map(
          (w) => dateKey(
            weekStart(DateTime.fromMillisecondsSinceEpoch(integer(w['date']))),
          ),
        )
        .toSet();
    var current = weekStart(now), count = 0;
    if (!weeks.contains(dateKey(current))) {
      current = DateTime(current.year, current.month, current.day - 7);
    }
    while (weeks.contains(dateKey(current))) {
      count++;
      current = DateTime(current.year, current.month, current.day - 7);
    }
    return count;
  }

  Map<int, double> get records {
    final result = <int, double>{};
    for (final w in valid) {
      for (final e in rows(w['entries'])) {
        if (loggingMode(e) != 'Strength') continue;
        for (final s in rows(e['sets'])) {
          if (s['type'] == 'Warm-up') continue;
          final id = integer(e['id']);
          result[id] = max(result[id] ?? 0, number(s['weight']));
        }
      }
    }
    return result;
  }

  Map<String, int> muscles({bool workingOnly = false}) {
    final result = <String, int>{};
    for (final w in week) {
      for (final e in rows(w['entries'])) {
        final count = rows(e['sets'])
            .where((s) => !workingOnly || s['type'] != 'Warm-up')
            .length;
        result['${e['muscle']}'] = (result['${e['muscle']}'] ?? 0) + count;
      }
    }
    return result;
  }
}
