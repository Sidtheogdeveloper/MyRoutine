import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:myroutine/cardio.dart';
import 'package:myroutine/cardio_data.dart';
import 'package:myroutine/cardio_tracker.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/theme.dart';

Json fix(double lon, int time, {double accuracy = 5}) => {
  'lat': 0.0,
  'lon': lon,
  'time': time,
  'accuracy': accuracy,
};

class MemoryCardioStore extends RoutineStore {
  bool fail = false;
  @override
  Future<void> save() async {
    if (fail) throw StateError('Disk full');
    notifyListeners();
  }
}

class FakeLocation implements CardioLocation {
  String? denied;
  final fixes = StreamController<Json>.broadcast(sync: true);
  @override
  Future<void> authorize() async {
    if (denied != null) throw StateError(denied!);
  }

  @override
  Stream<Json> positions(String activity) => fixes.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('GPS distance, jitter, poor accuracy and jumps are filtered', () {
    final t = CardioTrack('Running', 1000);
    expect(t.addFix(fix(0, 1000)), isTrue);
    expect(t.addFix(fix(.00001, 2000)), isFalse);
    expect(t.addFix(fix(.0001, 6000)), isTrue);
    expect(t.meters, closeTo(11.12, .1));
    expect(t.addFix(fix(.0002, 7000, accuracy: 90)), isFalse);
    expect(t.addFix(fix(.0002, 8000)), isTrue);
    expect(t.meters, closeTo(11.12, .1));
    expect(t.addFix(fix(1, 9000)), isFalse);
    expect(t.addFix(fix(.0003, 10000)), isTrue);
    expect(t.meters, closeTo(11.12, .1));
  });
  test('Pauses, missing GPS and restored sessions never bridge gaps', () {
    final t = CardioTrack('Walking', 1000);
    t.addFix(fix(0, 1000));
    t.addFix(fix(.0001, 6000));
    t.breakSegment();
    t.addFix(fix(.01, 11000));
    t.addFix(fix(.0101, 16000));
    expect(t.meters, closeTo(22.24, .1));
    t.addFix(fix(.02, 60000));
    expect(t.meters, closeTo(22.24, .1));
    final restored = CardioTrack.restore(t.data);
    restored.addFix(fix(.0201, 65000));
    expect(restored.meters, closeTo(t.meters, .001));
    expect(restored.addFix(fix(.0202, 64000)), isFalse);
  });
  test('Pace uses active duration and backup GPS data is validated', () {
    expect(cardioPace(1000, 300000), '5:00');
    expect(cardioPace(0, 300000), '—');
    expect(cardioTime(3661000), '1:01:01');
    final t = CardioTrack('Cycling', 1000)..addFix(fix(0, 1000));
    validateCardio(t.data);
    final bad = copyJson(t.data);
    bad['points'][0]['lat'] = 100;
    expect(() => validateCardio(bad), throwsFormatException);
    expect(
      () => validateCardio({...t.data, 'distanceMeters': double.nan}),
      throwsFormatException,
    );
  });

  group('GPS recording lifecycle', () {
    late MemoryCardioStore store;
    late FakeLocation location;
    late CardioTracker tracker;
    late DateTime time;
    setUp(() {
      store = MemoryCardioStore();
      location = FakeLocation();
      time = DateTime(2026, 10, 26);
      tracker = CardioTracker(store, location: location, now: () => time);
    });
    tearDown(() async {
      tracker.dispose();
      await location.fixes.close();
    });
    void emit(double lon, int seconds) {
      time = time.add(Duration(seconds: seconds));
      location.fixes.add(fix(lon, time.millisecondsSinceEpoch));
    }

    test('Permission failure never starts recording', () async {
      location.denied = 'Permission denied';
      await tracker.startOrResume();
      expect(tracker.running, isFalse);
      expect(tracker.hasSession, isFalse);
      expect(tracker.error, contains('Permission denied'));
      expect(location.fixes.hasListener, isFalse);
    });
    test(
      'Pause cancels GPS and freezes time; resume starts a new segment',
      () async {
        await tracker.startOrResume();
        emit(0, 1);
        emit(.0001, 5);
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tracker.pause();
        final elapsed = tracker.elapsedMillis;
        expect(elapsed, greaterThan(0));
        expect(location.fixes.hasListener, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(tracker.elapsedMillis, elapsed);
        expect(store.data['cardioDraft']['elapsedMillis'], elapsed);
        await tracker.startOrResume();
        emit(1, 5);
        expect(tracker.track!.meters, closeTo(11.12, .1));
        await tracker.discard();
        expect(location.fixes.hasListener, isFalse);
        expect(store.data['cardioDraft'], isNull);
      },
    );
    test('Stream failure pauses and preserves the recoverable route', () async {
      await tracker.startOrResume();
      emit(0, 1);
      emit(.0001, 5);
      location.fixes.addError(StateError('Location disabled'));
      await Future<void>.delayed(Duration.zero);
      expect(tracker.running, isFalse);
      expect(tracker.error, contains('Location disabled'));
      expect(tracker.gpsStatus, contains('Paused'));
      expect(store.data['cardioDraft']['points'], hasLength(2));
    });
    test('Recovery stays paused and excludes time while app was closed', () {
      final t = CardioTrack('Cycling', 1000);
      t.data['elapsedMillis'] = 300000;
      store.data['cardioDraft'] = t.data;
      final recovered = CardioTracker(store, location: location);
      expect(recovered.running, isFalse);
      expect(recovered.elapsedMillis, 300000);
      expect(location.fixes.hasListener, isFalse);
      recovered.dispose();
    });
  });

  testWidgets(
    'Cardio page shows activity selection and large text without overflow',
    (tester) async {
      final store = MemoryCardioStore(), location = FakeLocation();
      final tracker = CardioTracker(store, location: location);
      await tester.pumpWidget(
        MaterialApp(
          theme: routineTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 700),
              textScaler: TextScaler.linear(1.5),
            ),
            child: Scaffold(
              body: SizedBox(width: 320, child: CardioPage(tracker: tracker)),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Cycling'));
      await tester.pump();
      await tester.scrollUntilVisible(find.text('Start cycling'), 250);
      expect(find.text('Start cycling'), findsOneWidget);
      expect(find.text('AVG SPEED · KM/H'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      tracker.dispose();
      await location.fixes.close();
    },
  );

  testWidgets('Saved GPS route fills the available drawing area', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CardioRoute(
                    points: [
                      {...fix(0, 1000), 'segment': 0},
                      {...fix(.001, 11000), 'segment': 0},
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final paint = find.descendant(
      of: find.byType(CardioRoute),
      matching: find.byType(CustomPaint),
    );
    expect(tester.getSize(paint.last), const Size(320, 210));
    expect(tester.takeException(), isNull);
  });

  test('GPS workout persists, preserves strength draft, backs up and deletes with undo', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('cardio-store-');
    final store = RoutineStore(databasePath: '${dir.path}/state.db');
    try {
      await store.load();
      await store.start('Strength draft', []);
      final t = CardioTrack('Cycling', 1000);
      t.data['elapsedMillis'] = 300000;
      t.addFix(fix(0, 1000));
      t.addFix(fix(.0001, 6000));
      await store.update('cardioDraft', t.data);
      final w = await store.finishCardio(t.data);
      expect(store.draft!['name'], 'Strength draft');
      expect(store.data['cardioDraft'], isNull);
      expect(w['entries'][0]['sets'][0]['seconds'], 300);
      expect(w['entries'][0]['sets'][0]['distance'], closeTo(.01112, .0001));
      final backup = store.backup();
      await store.deleteWorkout(w);
      expect(store.workouts, isEmpty);
      await store.undoDelete(w);
      expect(store.workouts.single['cardio']['points'], hasLength(2));
      await store.restore(backup);
      expect(store.workouts.single['cardio'], w['cardio']);
      final bad = jsonDecode(backup);
      bad['data']['workouts'][0]['cardio']['points'][0]['lon'] = 999;
      await expectLater(store.restore(jsonEncode(bad)), throwsFormatException);
      expect(store.workouts.single['cardio'], w['cardio']);
      await store.update('cardioDraft', t.data);
      await expectLater(store.restore(backup), throwsStateError);
      await store.close();
      final reopened = RoutineStore(databasePath: '${dir.path}/state.db');
      await reopened.load();
      expect(reopened.workouts.single['cardio']['points'], hasLength(2));
      expect(reopened.data['cardioDraft']['activity'], 'Cycling');
      await reopened.close();
    } finally {
      await store.close();
      await dir.delete(recursive: true);
    }
  });
  test('Failed cardio save rolls back history and preserves draft', () async {
    final store = MemoryCardioStore();
    final t = CardioTrack('Running', 1000);
    t.data['elapsedMillis'] = 10000;
    await store.update('cardioDraft', t.data);
    store.fail = true;
    await expectLater(store.finishCardio(t.data), throwsStateError);
    expect(store.workouts, isEmpty);
    expect(store.data['cardioDraft'], t.data);
  });
}
