import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory temporary;
  late RoutineStore store;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('myroutine-test-');
    store = RoutineStore(databasePath: '${temporary.path}/state.db');
    await store.load();
  });
  tearDown(() async {
    await store.close();
    await temporary.delete(recursive: true);
  });
  test('Bundled catalog and kg/lb conversion', () {
    expect(store.catalog.length, 397);
    expect(store.catalog.first['name'], 'Barbell Bench Press');
    store.data['unit'] = 'lb';
    expect(store.storedWeight(store.displayWeight(60)), closeTo(60, .0001));
  });
  test('Finish saves only checked sets and survives reopening', () async {
    final entry = store.entry(store.catalog.first, sets: 2);
    entry['sets'][0]['complete'] = true;
    entry['sets'][0]['weight'] = 60;
    await store.start('Push', [entry]);
    final saved = await store.finish(store.draft!);
    expect(setCount(saved), 1);
    expect(store.draft, isNull);
    expect(store.stats.xp, 110);
    await store.close();
    store = RoutineStore(databasePath: '${temporary.path}/state.db');
    await store.load();
    expect(store.workouts.length, 1);
    expect(setCount(store.workouts.first), 1);
    expect(store.stats.totalVolume, 480);
  });
  test('Empty workout is rejected and draft kept', () async {
    await store.start('Empty', []);
    await expectLater(store.finish(store.draft!), throwsFormatException);
    expect(store.draft, isNotNull);
    expect(store.workouts, isEmpty);
  });
  test('Complete backup round trip preserves draft and preferences', () async {
    await store.start('Draft', [store.entry(store.catalog.first)]);
    store.data['profile'] = {'name': 'Sam', 'weightKg': 70};
    store.data['unit'] = 'lb';
    store.data['favorites'] = [1];
    store.data['bodyweights'] = [
      {'date': 123, 'kg': 70},
    ];
    await store.save();
    final backup = store.backup();
    await store.update('draft', null);
    await store.update('favorites', []);
    await store.restore(backup);
    expect(store.draft!['name'], 'Draft');
    expect(store.data['favorites'], [1]);
    expect(store.unit, 'lb');
    expect(store.profile!['name'], 'Sam');
  });
  test('Malformed backup never replaces existing history', () async {
    final before = store.backup();
    await expectLater(
      store.restore('{"format":"other"}'),
      throwsFormatException,
    );
    expect(store.backup(), before);
  });
  test('Native Room data, favorites, routine and draft migrate once', () async {
    await store.close();
    final legacy = {
      'exercises': [
        {
          'id': 42,
          'name': 'Legacy press',
          'muscleGroup': 'Chest',
          'secondaryMuscles': 'Triceps',
          'equipment': 'Barbell',
          'compoundOrIsolation': 'Compound',
          'difficulty': 'Intermediate',
        },
      ],
      'user_profile': [
        {'name': 'Legacy', 'weightKg': 72},
      ],
      'workouts': [
        {
          'id': 5,
          'name': 'Old push',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'durationSeconds': 600,
          'caloriesBurnt': 20,
        },
      ],
      'workout_sets': [
        {'workoutId': 5, 'exerciseId': 42, 'reps': 10, 'weight': 30},
      ],
      'weekly_routines': [
        {
          'id': 1,
          'dayOfWeek': 1,
          'routineName': 'Monday',
          'isRestDay': 0,
          'effectiveFrom': 1,
        },
      ],
      'routine_exercises': [
        {
          'routineId': 1,
          'exerciseId': 42,
          'targetSets': 3,
          'targetReps': 10,
          'orderIndex': 0,
        },
      ],
      'training': {
        'weeklyGoal': 3,
        'favorites': ['42'],
        'questXp': 100,
      },
      'draft': jsonEncode({
        'start': 1,
        'name': 'Unfinished',
        'exercises': [
          {
            'id': 42,
            'sets': [
              {'weight': 20, 'reps': 8, 'complete': true},
            ],
          },
        ],
      }),
    };
    store = RoutineStore(
      databasePath: '${temporary.path}/legacy.db',
      legacyReader: () async => jsonEncode(legacy),
    );
    await store.load();
    expect(store.profile!['name'], 'Legacy');
    expect(store.workouts.single['entries'][0]['name'], 'Legacy press');
    expect(store.stats.totalVolume, 300);
    expect(store.data['favorites'], [42]);
    expect(store.routine(1)!['entries'].length, 1);
    expect(store.draft!['name'], 'Unfinished');
    await store.close();
    store = RoutineStore(
      databasePath: '${temporary.path}/legacy.db',
      legacyReader: () async => throw StateError('Must not import twice'),
    );
    await store.load();
    expect(store.workouts.length, 1);
    expect(store.stats.xp, 210);
  });
}
