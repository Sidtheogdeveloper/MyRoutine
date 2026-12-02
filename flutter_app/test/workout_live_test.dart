import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/workout_live.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('workout_live_test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'Workout activity follows set progress, pause, and completion',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'workoutLive' ? true : null;
      });
      final live = WorkoutLive(channel: channel, mobile: true);
      final start = DateTime.now().millisecondsSinceEpoch - 30000;
      final first = <String, dynamic>{'complete': false};
      final draft = <String, dynamic>{
        'date': start,
        'name': '  Upper body  ',
        'pausedAt': 0,
        'pausedMillis': 5000,
        'entries': [
          {
            'sets': [
              first,
              {'complete': false},
            ],
          },
        ],
      };

      await live.sync(draft);
      await live.sync({...draft, 'unrelated': true});
      expect(calls, hasLength(1));
      expect(calls.single.method, 'workoutLive');
      final active = calls.single.arguments as Map;
      expect(active['title'], 'Upper body');
      expect(active['startedAtMillis'], start + 5000);
      expect(active['completedSets'], 0);
      expect(active['totalSets'], 2);
      expect(active['paused'], isFalse);

      first['complete'] = true;
      await live.sync(draft);
      expect((calls.last.arguments as Map)['completedSets'], 1);

      await live.sync({...draft, 'pausedAt': start + 21000});
      final paused = calls.last.arguments as Map;
      expect(paused['paused'], isTrue);
      expect(paused['elapsedSeconds'], 16);

      await live.sync(null);
      await live.sync(null);
      expect(calls.map((call) => call.method), [
        'workoutLive',
        'workoutLive',
        'workoutLive',
        'clearWorkoutLive',
      ]);
    },
  );

  test(
    'A failed platform update does not block clearing the activity',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'workoutLive') {
          throw PlatformException(code: 'denied');
        }
        return null;
      });
      final live = WorkoutLive(channel: channel, mobile: true);
      final draft = <String, dynamic>{
        'date': 1000,
        'name': 'Session',
        'entries': <Json>[],
      };
      await live.sync(draft);
      await live.sync(draft, refresh: true);
      await live.sync(null);
      expect(calls, ['workoutLive', 'workoutLive', 'clearWorkoutLive']);
    },
  );
}
