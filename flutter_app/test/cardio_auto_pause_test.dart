import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/cardio_motion.dart';
import 'package:myroutine/cardio_live.dart';
import 'package:myroutine/cardio_data.dart';
import 'package:myroutine/cardio_tracker.dart';
import 'package:myroutine/cardio_steps.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

Json gps(double lon, int time, {double accuracy = 5, double speed = 0}) => {
  'lat': 0.0,
  'lon': lon,
  'time': time,
  'accuracy': accuracy,
  'speed': speed,
  'speedAccuracy': .2,
};

class LiveProbe implements CardioLive {
  final events = StreamController<Json>.broadcast(sync: true);
  final states = <Json>[];
  int clears = 0;
  @override
  Stream<Json> get actions => events.stream;
  @override
  Future<bool> publish(Json state, {bool start = false}) async {
    states.add({...copyJson(state), 'start': start});
    return true;
  }

  @override
  Future<void> clear() async {
    clears++;
  }
}

class MotionLocation implements CardioLocation {
  final fixes = StreamController<Json>.broadcast(sync: true);
  int authorizations = 0;
  @override
  Future<void> authorize() async {
    authorizations++;
  }

  @override
  Stream<Json> positions(String activity) => fixes.stream;
}

class MotionStore extends RoutineStore {
  bool fail = false;
  @override
  Future<void> save() async {
    if (fail) throw StateError('Storage full');
    notifyListeners();
  }
}

class QuietVoice implements CardioVoice {
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stop() async {}
}

class StepProbe implements CardioSteps {
  int starts = 0;
  int count = 0;
  @override
  Future<bool> start() async {
    starts++;
    count = 0;
    return true;
  }

  @override
  Future<int?> read() async => count;

  @override
  Future<int?> stop() async => count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Cardio preserves steps across paused recording segments', () async {
    final store = MotionStore(),
        location = MotionLocation(),
        live = LiveProbe();
    final sensor = StepProbe();
    final tracker = CardioTracker(
      store,
      location: location,
      voice: QuietVoice(),
      live: live,
      steps: sensor,
    )..selectedActivity = 'Walking';
    await tracker.startOrResume();
    sensor.count = 24;
    await tracker.pause();
    expect(store.data['cardioDraft']['steps'], 24);
    sensor.count = 50;
    await tracker.startOrResume();
    sensor.count = 12;
    await tracker.pause();
    expect(store.data['cardioDraft']['steps'], 36);
    expect(sensor.starts, 2);
    await tracker.discard();
    tracker.selectedActivity = 'Cycling';
    await tracker.startOrResume();
    expect(sensor.starts, 2);
    tracker.dispose();
    await location.fixes.close();
    await live.events.close();
  });
  testWidgets('A failed checkpoint pauses GPS and the live display together', (
    tester,
  ) async {
    final store = MotionStore(),
        location = MotionLocation(),
        live = LiveProbe();
    final tracker = CardioTracker(
      store,
      location: location,
      voice: QuietVoice(),
      live: live,
      steps: StepProbe(),
    );
    await tracker.startOrResume();
    store.fail = true;
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(tracker.running, isFalse);
    expect(tracker.error, contains('could not be saved'));
    expect(live.states.last['phase'], 'paused');
    expect(location.fixes.hasListener, isFalse);
    tracker.dispose();
    await tester.pump();
    await location.fixes.close();
    await live.events.close();
  });
  testWidgets('Auto-paused sessions keep refreshing their live display', (
    tester,
  ) async {
    final store = MotionStore(),
        location = MotionLocation(),
        live = LiveProbe();
    var time = DateTime(2026, 10, 28);
    final tracker = CardioTracker(
      store,
      location: location,
      voice: QuietVoice(),
      live: live,
      steps: StepProbe(),
      now: () => time,
    );
    await tracker.startOrResume();
    for (var i = 0; i < 9; i++) {
      time = time.add(const Duration(seconds: 2));
      location.fixes.add(gps(0, time.millisecondsSinceEpoch));
    }
    await tester.pump();
    expect(tracker.autoPaused, isTrue);
    final count = live.states.length;
    time = time.add(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(live.states.length, greaterThan(count));
    expect(live.states.last['phase'], 'autoPaused');
    tracker.dispose();
    await tester.pump();
    await location.fixes.close();
    await live.events.close();
  });
  test(
    'Stationary GPS triggers one auto-pause, movement needs sustained fixes',
    () {
      final m = CardioMotion();
      var result = MotionChange.none;
      for (var s = 0; s <= 16; s += 2) {
        result = m.observe(gps(0, 1000 + s * 1000), 'Running', paused: false);
      }
      expect(result, MotionChange.pause);
      expect(
        m.observe(gps(.0001, 20000, speed: 2), 'Running', paused: true),
        MotionChange.none,
      );
      expect(
        m.observe(gps(.0002, 22000, speed: 2), 'Running', paused: true),
        MotionChange.none,
      );
      expect(
        m.observe(gps(.0003, 24000, speed: 2), 'Running', paused: true),
        MotionChange.resume,
      );
    },
  );
  test(
    'GPS jitter stays still; poor accuracy and missing GPS never imply stopped',
    () {
      final m = CardioMotion();
      var result = MotionChange.none;
      for (var s = 0; s <= 16; s += 2) {
        result = m.observe(
          gps(s % 4 == 0 ? .00002 : -.00002, 1000 + s * 1000, accuracy: 8),
          'Running',
          paused: false,
        );
      }
      expect(result, MotionChange.pause);
      m.reset();
      for (var s = 0; s < 60; s += 2) {
        expect(
          m.observe(
            gps(0, 1000 + s * 1000, accuracy: 50),
            'Running',
            paused: false,
          ),
          MotionChange.none,
        );
      }
      m.reset();
      expect(
        m.observe(gps(0, 1000), 'Running', paused: false),
        MotionChange.none,
      );
      expect(
        m.observe(gps(0, 40000), 'Running', paused: false),
        MotionChange.none,
      );
    },
  );
  test('Slow walking does not pause when GPS speed shows real movement', () {
    final m = CardioMotion();
    for (var i = 0; i < 30; i++) {
      expect(
        m.observe(
          gps(i * .00001, 1000 + i * 2000, speed: .8),
          'Walking',
          paused: false,
        ),
        MotionChange.none,
      );
    }
  });
  test('GPS jumps cannot trigger auto-resume', () {
    final m = CardioMotion();
    m.observe(gps(0, 1000), 'Running', paused: true);
    expect(m.observe(gps(1, 3000), 'Running', paused: true), MotionChange.none);
    expect(m.observe(gps(0, 5000), 'Running', paused: true), MotionChange.none);
  });

  group('Auto-pause and notification integration', () {
    late MotionStore store;
    late MotionLocation location;
    late LiveProbe live;
    late CardioTracker tracker;
    late DateTime time;
    setUp(() {
      store = MotionStore();
      location = MotionLocation();
      live = LiveProbe();
      time = DateTime(2026, 10, 27);
      final draft = CardioTrack('Running', time.millisecondsSinceEpoch);
      draft.data['elapsedMillis'] = 20000;
      store.data['cardioDraft'] = draft.data;
      tracker = CardioTracker(
        store,
        location: location,
        voice: QuietVoice(),
        live: live,
        now: () => time,
      );
    });
    tearDown(() async {
      tracker.dispose();
      await location.fixes.close();
      await live.events.close();
    });
    void emit(double lon, int seconds, {double speed = 0}) {
      time = time.add(Duration(seconds: seconds));
      location.fixes.add(gps(lon, time.millisecondsSinceEpoch, speed: speed));
    }

    test(
      'Auto-pause freezes time and distance while GPS keeps monitoring',
      () async {
        await tracker.startOrResume();
        for (var i = 0; i < 9; i++) {
          emit(0, 2);
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(tracker.autoPaused, isTrue);
        expect(tracker.running, isTrue);
        expect(location.fixes.hasListener, isTrue);
        final elapsed = tracker.elapsedMillis, meters = tracker.track!.meters;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(tracker.elapsedMillis, elapsed);
        expect(tracker.track!.meters, meters);
        expect(live.states.last['phase'], 'autoPaused');
        emit(.0001, 2, speed: 2);
        emit(.0002, 2, speed: 2);
        emit(.0003, 2, speed: 2);
        expect(tracker.autoPaused, isFalse);
        expect(tracker.track!.meters, meters);
        emit(.0004, 2, speed: 2);
        expect(tracker.track!.meters, greaterThan(meters));
        expect(tracker.track!.data['autoPauseCount'], 1);
        expect(tracker.track!.data['autoPausedMillis'], 6000);
        await tracker.pause();
        time = time.add(const Duration(minutes: 1));
        await tracker.startOrResume();
        expect(tracker.track!.data['autoPausedMillis'], 6000);
      },
    );
    test('Manual pause cancels GPS and cannot auto-resume', () async {
      await tracker.startOrResume();
      await tracker.pause();
      expect(tracker.running, isFalse);
      expect(location.fixes.hasListener, isFalse);
      for (var i = 0; i < 10; i++) {
        emit(i * .0001, 2, speed: 2);
      }
      expect(tracker.phase, 'paused');
      expect(live.states.last['phase'], 'paused');
    });
    test('Auto-pause can be disabled without dropping a recording', () async {
      await tracker.configure({'autoPause': false});
      await tracker.startOrResume();
      for (var i = 0; i < 20; i++) {
        emit(0, 2);
      }
      expect(tracker.autoPaused, isFalse);
      expect(tracker.running, isTrue);
    });
    test('Current notification actions work; stale session and state actions are ignored', () async {
      await tracker.startOrResume();
      live.events.add({
        'action': 'pause',
        'sessionKey': 'old',
        'phase': 'recording',
      });
      await Future<void>.delayed(Duration.zero);
      expect(tracker.running, isTrue);
      live.events.add({
        'action': 'pause',
        'sessionKey': tracker.sessionKey,
        'phase': 'recording',
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(tracker.phase, 'paused');
      final count = location.authorizations;
      live.events.add({
        'action': 'resume',
        'sessionKey': tracker.sessionKey,
        'phase': 'recording',
      });
      await Future<void>.delayed(Duration.zero);
      expect(location.authorizations, count);
      live.events.add({
        'action': 'resume',
        'sessionKey': tracker.sessionKey,
        'phase': 'paused',
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(tracker.running, isTrue);
      live.events.add({
        'action': 'finish',
        'sessionKey': tracker.sessionKey,
        'phase': 'recording',
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(tracker.hasSession, isFalse);
      expect(store.workouts, hasLength(1));
      expect(live.clears, greaterThanOrEqualTo(2));
    });
    test('Recovered sessions remain manually paused with auto-pause preferences preserved', () {
      expect(tracker.phase, 'paused');
      expect(tracker.autoPaused, isFalse);
      expect(location.fixes.hasListener, isFalse);
    });
  });
}
