import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:myroutine/cardio_data.dart';
import 'package:myroutine/cardio_tracker.dart';
import 'package:myroutine/duration_fields.dart';
import 'package:myroutine/feature_screens.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/theme.dart';
import 'package:myroutine/training_features.dart';

class FeatureMemoryStore extends RoutineStore {
  @override
  Future<void> save() async {
    notifyListeners();
  }
}

class VoiceProbe implements CardioVoice {
  final messages = <String>[];
  int stopped = 0;
  @override
  Future<void> speak(String text) async {
    messages.add(text);
  }

  @override
  Future<void> stop() async {
    stopped++;
  }
}

class LocationProbe implements CardioLocation {
  final controller = StreamController<Json>.broadcast(sync: true);
  @override
  Future<void> authorize() async {}
  @override
  Stream<Json> positions(String activity) => controller.stream;
}

Json sample(double meters, int millis) => {
  'distanceMeters': meters,
  'elapsedMillis': millis,
};
Json session(String name, int day, String notes, List<Json> entries) => {
  'id': day,
  'name': name,
  'date': DateTime(2026, 10, day).millisecondsSinceEpoch,
  'notes': notes,
  'duration': 600,
  'entries': entries,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Hold pause/resume excludes pauses and stop fills seconds', () {
    final set = newSet();
    set['holdStartedAt'] = 1000;
    pauseHold(set, 3450);
    expect(holdMillis(set, 10000), 2450);
    set['holdStartedAt'] = 11000;
    stopHold(set, 12500);
    expect(set['seconds'], 4);
    expect(set['holdStartedAt'], 0);
    expect(set['holdElapsedMillis'], 0);
    expect(parseDuration('20', '30'), 1230);
    expect(parseDuration('1', '60'), isNull);
    expect(parseDuration('-1', '0'), isNull);
    expect(parseDuration('1440', '1'), isNull);
  });
  test(
    'Kilometre splits interpolate crossings and include partial final lap',
    () {
      final c = {
        'distanceMeters': 2500.0,
        'elapsedMillis': 800000,
        'points': [sample(0, 0), sample(1500, 450000), sample(2500, 800000)],
      };
      final splits = kilometreSplits(c);
      expect(splits.map((s) => s['millis']), [300000, 325000, 175000]);
      expect(splits.last['meters'], 500);
      expect(splits.last['complete'], false);
      expect(kilometreSplits({'distanceMeters': 1000, 'points': []}), isEmpty);
    },
  );
  test(
    'Fastest 5 km searches rolling windows rather than only the first five',
    () {
      final c = {
        'points': [
          sample(0, 0),
          sample(1000, 400000),
          sample(2000, 700000),
          sample(3000, 1000000),
          sample(4000, 1300000),
          sample(5000, 1600000),
          sample(6000, 1900000),
        ],
      };
      expect(fastestFiveK(c), 1500000);
      expect(
        fastestFiveK({
          'points': [sample(0, 0), sample(4999, 10000)],
        }),
        isNull,
      );
      final pauseAtStart = {
        'points': [sample(0, 0), sample(0, 100000), sample(5000, 1600000)],
      };
      expect(fastestFiveK(pauseAtStart), 1500000);
      expect(
        fastestFiveK({
          'points': [
            {'lat': 0.0},
            sample(5000, 1000000),
            sample(6000, 1200000),
          ],
        }),
        isNull,
      );
    },
  );
  test(
    'Personal bests exclude warmups, recognize plank holds, rides and reps',
    () {
      final w = session('Push day', 26, '', [
        {
          'id': 1,
          'name': 'Plank',
          'mode': 'Timed',
          'sets': [
            {...newSet(), 'seconds': 90, 'complete': true},
          ],
        },
        {
          'id': 2,
          'name': 'Push-up',
          'mode': 'Bodyweight',
          'sets': [
            {...newSet(reps: 100), 'type': 'Warm-up'},
            {...newSet(reps: 25), 'complete': true},
            {...newSet(reps: 50), 'complete': false},
          ],
        },
      ]);
      final ride = session('Ride', 27, '', [])
        ..['cardio'] = {'activity': 'Cycling', 'distanceMeters': 15000};
      final records = personalBests([w, ride]);
      expect(records.firstWhere((r) => r['kind'] == 'seconds')['value'], 90);
      expect(
        records.firstWhere((r) => r['kind'] == 'distance')['value'],
        15000,
      );
      expect(records.firstWhere((r) => r['kind'] == 'reps')['value'], 25);
    },
  );
  test('Workout search combines exercise/routine/notes/date terms and inclusive dates', () {
    final w = [
      session('Push routine', 26, 'Felt strong', [
        {'name': 'Bench press'},
      ]),
      session('Easy run', 27, 'Morning park', [
        {'name': 'Running'},
      ]),
    ];
    expect(workoutSearch(w, 'push BENCH strong').single['id'], 26);
    expect(workoutSearch(w, '2026-10-27').single['id'], 27);
    expect(
      workoutSearch(
        w,
        '',
        from: DateTime(2026, 10, 26),
        through: DateTime(2026, 10, 26),
      ).single['id'],
      26,
    );
    expect(workoutSearch(w, 'press park'), isEmpty);
  });
  test(
    'Reminder and goal validation rejects duplicates and impossible times',
    () {
      expect(
        () => validateTrainingSettings({
          'reminders': [
            {'day': 1, 'hour': 18, 'minute': 0, 'enabled': true},
            {'day': 1, 'hour': 19, 'minute': 0, 'enabled': true},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => validateTrainingSettings({
          'reminders': [
            {'day': 2, 'hour': 25, 'minute': 0, 'enabled': true},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => validateCardioPreferences({'goalMeters': double.infinity}),
        throwsFormatException,
      );
    },
  );
  test(
    'Optional voice announces milestones once, and pause stops speech',
    () async {
      final store = FeatureMemoryStore();
      final draft = CardioTrack('Running', 1000);
      draft.data['elapsedMillis'] = 10000;
      draft.data.addAll({
        'goalMeters': 1.0,
        'goalSeconds': 1,
        'audioCues': true,
      });
      store.data['cardioDraft'] = draft.data;
      final location = LocationProbe(), voice = VoiceProbe();
      var time = DateTime(2026, 10, 27);
      final tracker = CardioTracker(
        store,
        location: location,
        voice: voice,
        now: () => time,
      );
      await tracker.startOrResume();
      for (var i = 0; i < 3; i++) {
        time = time.add(const Duration(seconds: 5));
        location.controller.add({
          'lat': 0.0,
          'lon': i * .0001,
          'time': time.millisecondsSinceEpoch,
          'accuracy': 5.0,
        });
      }
      expect(
        voice.messages.where((s) => s.contains('Time goal reached')),
        hasLength(1),
      );
      expect(
        voice.messages.where((s) => s.contains('Distance goal reached')),
        hasLength(1),
      );
      await tracker.pause();
      expect(voice.stopped, greaterThan(0));
      tracker.dispose();
      await location.controller.close();
    },
  );
  testWidgets('Minutes and seconds editor stores duration without conversion', (
    tester,
  ) async {
    final set = newSet();
    await tester.pumpWidget(
      MaterialApp(
        theme: routineTheme(),
        home: Scaffold(
          body: DurationEditor(
            set: set,
            label: 'Plank',
            changed: () {},
            timer: false,
          ),
        ),
      ),
    );
    await tester.enterText(find.widgetWithText(TextField, 'Minutes'), '2');
    await tester.enterText(
      find.widgetWithText(TextField, 'Seconds (0–59)'),
      '30',
    );
    await tester.tap(find.text('Use duration'));
    await tester.pumpAndSettle();
    expect(set['seconds'], 150);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Workout search opens matching sessions', (tester) async {
    final store = FeatureMemoryStore();
    store.data['workouts'] = [
      session('Push routine', 26, 'Felt strong', [
        {'name': 'Bench press'},
      ]),
      session('Run', 27, '', []),
    ];
    Json? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: routineTheme(),
        home: WorkoutSearchScreen(
          store: store,
          open: (w) async {
            selected = w;
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'bench strong');
    await tester.pump();
    expect(find.text('Push routine'), findsOneWidget);
    expect(find.text('Run'), findsNothing);
    await tester.tap(find.text('Push routine'));
    await tester.pump();
    expect(selected!['id'], 26);
  });
  test('Goals, split samples, reminders and paused hold survive SQLite and JSON backup', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('training-features-');
    final store = RoutineStore(databasePath: '${dir.path}/state.db');
    try {
      await store.load();
      await store.saveReminders([
        {'day': 2, 'hour': 18, 'minute': 30, 'enabled': true},
      ]);
      await store.update('cardioPreferences', {
        'goalMeters': 5000,
        'goalSeconds': 1800,
        'audioCues': true,
      });
      final entry = store.entry({
        'id': 9876,
        'name': 'Plank',
        'mode': 'Timed',
        'muscle': 'Core',
      }, sets: 1);
      entry['sets'][0].addAll({'holdElapsedMillis': 12500, 'holdStartedAt': 0});
      await store.start('Core', [entry]);
      final backup = store.backup();
      await store.restore(backup);
      expect(store.data['reminders'][0]['minute'], 30);
      expect(store.draft!['entries'][0]['sets'][0]['holdElapsedMillis'], 12500);
      final bad = jsonDecode(backup);
      bad['data']['reminders'][0]['hour'] = -1;
      await expectLater(store.restore(jsonEncode(bad)), throwsFormatException);
      final old = jsonDecode(backup);
      old['data'].remove('reminders');
      old['data'].remove('cardioPreferences');
      await store.restore(jsonEncode(old));
      expect(store.data['reminders'], isEmpty);
      expect(store.data['cardioPreferences'], isEmpty);
    } finally {
      await store.close();
      await dir.delete(recursive: true);
    }
  });
}
