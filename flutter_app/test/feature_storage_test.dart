import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/planning.dart';
import 'package:myroutine/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory directory;
  late RoutineStore store;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('myroutine-features-');
    store = RoutineStore(databasePath: '${directory.path}/state.db');
    await store.load();
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RoutineStore.channel, null);
    await store.close();
    await directory.delete(recursive: true);
  });
  Future<Json> savedWorkout() async {
    final e = store.entry(store.catalog.first, sets: 1);
    e['sets'][0]['complete'] = true;
    e['sets'][0]['weight'] = 60.0;
    await store.start('Press', [e]);
    final session = store.draft!
      ..['date'] = DateTime.now()
          .subtract(const Duration(minutes: 10))
          .millisecondsSinceEpoch;
    return store.finish(session);
  }

  test(
    'The tour preference survives relaunch and stays outside workout data',
    () async {
      expect(store.featureTourPending, isFalse);
      final profile = {
        'name': 'Sam',
        'age': 28,
        'heightCm': 175,
        'weightKg': 70,
      };
      await store.saveProfile(profile, startTour: true);
      expect(store.featureTourPending, isTrue);
      await store.close();
      store = RoutineStore(databasePath: '${directory.path}/state.db');
      await store.load();
      expect(store.featureTourPending, isTrue);
      expect(store.data.containsKey('_featureTourPending'), isFalse);

      await store.finishFeatureTour();
      await store.close();
      store = RoutineStore(databasePath: '${directory.path}/state.db');
      await store.load();
      expect(store.featureTourPending, isFalse);
      expect(store.profile?['name'], 'Sam');
      await store.saveProfile({...profile, 'name': 'Sam R'}, startTour: true);
      expect(store.featureTourPending, isFalse);
    },
  );

  test('Quick starts resolve the catalog and use reps or timed targets', () {
    expect(workoutPresetNames, [
      'Push',
      'Pull',
      'Legs',
      'Full body',
      'Dumbbell only',
      'Bodyweight',
      'Core & holds',
      'Upper body',
    ]);
    // Backups can contain a shorter legacy catalog than the bundled one.
    store.data['catalog'] = [store.catalog.first];
    for (final name in workoutPresetNames) {
      final entries = presetEntries(store, name);
      expect(entries, hasLength(4), reason: name);
      validateEntries(entries);
    }

    final pushUp = presetEntries(store, 'Bodyweight').first;
    final logged = copyJson(pushUp);
    (logged['sets'] as List).first['weight'] = 12.5;
    store.data['workouts'] = [
      {
        'date': 1,
        'entries': [logged],
      },
    ];
    final bodyweight = presetEntries(store, 'Bodyweight');
    expect(bodyweight.map(loggingMode), everyElement('Bodyweight'));
    expect(rows(bodyweight.first['sets']).first['weight'], 0.0);

    final core = presetEntries(store, 'Core & holds');
    expect(core.map(loggingMode), [
      'Bodyweight',
      'Bodyweight',
      'Timed',
      'Timed',
    ]);
    final holds = core.skip(2).expand((entry) => rows(entry['sets']));
    expect(holds.map((set) => set['reps']), everyElement(0));
    expect(holds.map((set) => set['seconds']), [30, 30, 20, 20]);
  });

  test('Saved workout edits persist notes, date, duration, sets and recalculated calories', () async {
    final w = await savedWorkout();
    final edited = copyJson(w)
      ..['notes'] = 'Updated'
      ..['name'] = 'Edited'
      ..['duration'] = 1200
      ..['date'] = DateTime(2026, 10, 1).millisecondsSinceEpoch;
    edited['entries'][0]['sets'][0]['reps'] = 10;
    final result = await store.editWorkout(edited);
    expect(volume(result), 600);
    expect(result['calories'], closeTo(number(w['calories']) * 2, .1));
    await store.close();
    store = RoutineStore(databasePath: '${directory.path}/state.db');
    await store.load();
    expect(store.workouts.single['notes'], 'Updated');
    expect(store.workouts.single['duration'], 1200);
    expect(
      store.workouts.single['date'],
      DateTime(2026, 10, 1).millisecondsSinceEpoch,
    );
  });
  test(
    'Delete undo restores history and XP once without revoking earned rewards',
    () async {
      final w = await savedWorkout();
      final xp = store.stats.xp;
      final unlock = store.data['unlocks']['first'];
      await store.deleteWorkout(w);
      expect(store.stats.xp, 0);
      expect(store.data['unlocks']['first'], unlock);
      await store.undoDelete(w);
      await store.undoDelete(w);
      expect(store.workouts.length, 1);
      expect(store.stats.xp, xp);
    },
  );
  test(
    'Templates and progression settings survive full backup and reopening',
    () async {
      final e = store.entry(store.catalog.first, sets: 2)
        ..['superset'] = 'A'
        ..['restSeconds'] = 120
        ..['repMin'] = 6
        ..['repMax'] = 10
        ..['increment'] = 1.25;
      await store.saveTemplate({
        'name': 'Push A',
        'rest': false,
        'entries': [e],
      });
      store.data['progression'] = {
        '1': {'repMin': 6, 'repMax': 10, 'increment': 1.25},
      };
      store.data['routines'] = {
        '1': {
          'name': 'Monday',
          'rest': false,
          'entries': [e],
        },
      };
      store.data['water'] = {'2026-10-12': 4};
      store.data['bodyweights'] = [
        {'date': DateTime(2026, 10, 12).millisecondsSinceEpoch, 'kg': 70},
      ];
      store.data['questXp'] = 100;
      await store.save();
      final backup = store.backup();
      await store.update('templates', []);
      await store.restore(backup);
      expect(store.data['templates'].single['entries'][0]['superset'], 'A');
      expect(store.data['progression']['1']['repMin'], 6);
      expect(store.data['questXp'], 100);
      expect(store.data['water']['2026-10-12'], 4);
      final prepared = store.prepare(
        rows(store.data['templates'].single['entries']),
      );
      prepared[0]['sets'][0]['weight'] = 90;
      expect(
        store.data['templates'].single['entries'][0]['sets'][0]['weight'],
        0,
      );
      await store.close();
      store = RoutineStore(databasePath: '${directory.path}/state.db');
      await store.load();
      expect(store.data['templates'].length, 1);
      expect(store.routine(1)!['entries'][0]['restSeconds'], 120);
    },
  );
  test(
    'Malformed nested routine or draft backup is rejected without data loss',
    () async {
      await savedWorkout();
      final original = store.backup();
      final backup = Map<String, dynamic>.from(jsonDecode(original));
      backup['data']['routines'] = {
        '9': {'name': 'Invalid', 'rest': false, 'entries': []},
      };
      await expectLater(
        store.restore(jsonEncode(backup)),
        throwsFormatException,
      );
      expect(store.backup(), original);
      backup['data']['routines'] = {};
      backup['data']['draft'] = {
        'name': 'Broken',
        'date': 1,
        'entries': [
          {'id': 1, 'name': 'E', 'sets': 'wrong'},
        ],
      };
      await expectLater(
        store.restore(jsonEncode(backup)),
        throwsFormatException,
      );
      expect(store.backup(), original);
    },
  );
  test('Cardio and assisted data round-trip through backups and CSV', () async {
    final cardio = store.entry(store.catalog.first, sets: 1)
      ..['mode'] = 'Cardio';
    cardio['sets'][0].addAll({
      'reps': 0,
      'seconds': 600,
      'distance': 2.5,
      'complete': true,
    });
    await store.start('Run', [cardio]);
    await store.finish(store.draft!);
    final assisted = store.entry(store.catalog.first, sets: 1)
      ..['mode'] = 'Assisted'
      ..['bodyweight'] = 70.0;
    assisted['sets'][0].addAll({
      'reps': 10,
      'weight': 0.0,
      'assistance': 20.0,
      'complete': true,
    });
    await store.start('Pull', [assisted]);
    await store.finish(store.draft!);
    final backup = store.backup();
    await store.restore(backup);
    expect(store.workouts.length, 2);
    expect(store.stats.totalVolume, 500);
    expect(store.csv(), contains('assistance_kg'));
    expect(store.csv(), contains('Cardio'));
    expect(store.csv(), contains('Assisted'));
  });
  test(
    'Notification action deadline is reconciled into the persisted draft',
    () async {
      await store.start('Session', []);
      final deadline = DateTime.now()
          .add(const Duration(minutes: 2))
          .millisecondsSinceEpoch;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            RoutineStore.channel,
            (call) async =>
                call.method == 'restState' ? {'deadline': deadline} : null,
          );
      await store.reconcileRest();
      expect(store.draft!['rest'], deadline);
      await store.save();
      await store.close();
      store = RoutineStore(databasePath: '${directory.path}/state.db');
      await store.load();
      expect(store.draft!['rest'], deadline);
    },
  );
  test('Older Flutter backups without new fields remain restorable', () async {
    final backup = jsonDecode(store.backup());
    backup['data'].remove('templates');
    backup['data'].remove('progression');
    await store.restore(jsonEncode(backup));
    expect(store.data['templates'], isEmpty);
    expect(store.data['progression'], isEmpty);
  });
}
