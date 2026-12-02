import 'dart:math';

import 'models.dart';

typedef Trophy = ({
  String id,
  String name,
  String description,
  num target,
  num progress,
});

List<Trophy> trophies(TrainingStats stats) {
  final workouts = stats.valid;
  final weeks = <int>{};
  var routes = 0, distance = 0.0, run = 0.0, ride = 0.0, walk = 0.0;
  var plank = 0;
  for (final workout in workouts) {
    final week = weekStart(
      DateTime.fromMillisecondsSinceEpoch(integer(workout['date'])),
    );
    weeks.add(
      DateTime.utc(week.year, week.month, week.day).millisecondsSinceEpoch,
    );
    final cardio = workout['cardio'];
    if (cardio is Map) {
      routes++;
      final km = number(cardio['distanceMeters']) / 1000;
      distance += km;
      switch (cardio['activity']) {
        case 'Running':
          run = max(run, km);
        case 'Cycling':
          ride = max(ride, km);
        case 'Walking':
        case 'Hiking':
          walk = max(walk, km);
      }
    }
    for (final entry in rows(workout['entries'])) {
      if (loggingMode(entry) != 'Timed' ||
          !'${entry['name']}'.toLowerCase().contains('plank')) {
        continue;
      }
      for (final set in rows(entry['sets'])) {
        if (set['complete'] != false && set['type'] != 'Warm-up') {
          plank = max(plank, integer(set['seconds']));
        }
      }
    }
  }
  var longest = 0, consecutive = 0;
  int? previous;
  for (final week in weeks.toList()..sort()) {
    consecutive =
        previous != null &&
            week - previous == const Duration(days: 7).inMilliseconds
        ? consecutive + 1
        : 1;
    longest = max(longest, consecutive);
    previous = week;
  }
  Trophy trophy(
    String id,
    String name,
    String description,
    num progress,
    num target,
  ) => (
    id: id,
    name: name,
    description: description,
    progress: progress,
    target: target,
  );
  return [
    trophy('first', 'First rep', 'Save your first workout', workouts.length, 1),
    trophy(
      'ten',
      'Finding your rhythm',
      'Complete 10 workouts',
      workouts.length,
      10,
    ),
    trophy(
      'workouts25',
      'Building Momentum',
      'Complete 25 workouts',
      workouts.length,
      25,
    ),
    trophy(
      'fifty',
      'Iron regular',
      'Complete 50 workouts',
      workouts.length,
      50,
    ),
    trophy(
      'workouts100',
      'Century Athlete',
      'Complete 100 workouts',
      workouts.length,
      100,
    ),
    trophy(
      'hundred',
      'Century club',
      'Log 100 completed sets',
      stats.sets,
      100,
    ),
    trophy(
      'sets500',
      'Set Collector',
      'Log 500 completed sets',
      stats.sets,
      500,
    ),
    trophy(
      'volume',
      'Heavy hitter',
      'Track 10,000 kg of volume',
      stats.totalVolume,
      10000,
    ),
    trophy(
      'volume50000',
      'Iron Hauler',
      'Track 50,000 kg of volume',
      stats.totalVolume,
      50000,
    ),
    trophy(
      'streak',
      'Built on consistency',
      'Train in 4 consecutive weeks',
      longest,
      4,
    ),
    trophy(
      'streak8',
      'Eight-Week Habit',
      'Train in 8 consecutive weeks',
      longest,
      8,
    ),
    trophy(
      'streak13',
      'Quarter Strong',
      'Train in 13 consecutive weeks',
      longest,
      13,
    ),
    trophy('route1', 'First Route', 'Save a GPS cardio session', routes, 1),
    trophy('run5k', 'Five-K Finisher', 'Run 5 km in one GPS session', run, 5),
    trophy('ride25k', 'Long Ride', 'Ride 25 km in one GPS session', ride, 25),
    trophy(
      'walk5k',
      'Trail Walker',
      'Walk or hike 5 km in one GPS session',
      walk,
      5,
    ),
    trophy(
      'cardio100k',
      'Cardio Century',
      'Record 100 km of GPS cardio',
      distance,
      100,
    ),
    trophy('plank60', 'Steady Core', 'Complete a 60-second plank', plank, 60),
  ];
}
