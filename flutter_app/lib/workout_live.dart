import 'dart:io';

import 'package:flutter/services.dart';

import 'models.dart';
import 'store.dart';

typedef _WorkoutActivity = ({
  String title,
  int startedAtMillis,
  int pausedAtMillis,
  int completedSets,
  int totalSets,
});

class WorkoutLive {
  WorkoutLive({this._channel = RoutineStore.channel, bool? mobile})
    : _mobile = mobile ?? (Platform.isAndroid || Platform.isIOS);

  final MethodChannel _channel;
  final bool _mobile;
  Future<void> _updates = Future.value();
  _WorkoutActivity? _requested;
  int _revision = 0;

  Future<void> sync(Json? draft, {bool refresh = false}) {
    if (!_mobile) return Future.value();
    final activity = _activity(draft);
    if (!refresh && _revision != 0 && activity == _requested) return _updates;
    _requested = activity;
    final revision = ++_revision;
    _updates = _updates.then((_) async {
      if (revision != _revision) return;
      try {
        if (activity == null) {
          await _channel.invokeMethod<void>('clearWorkoutLive');
          return;
        }
        final paused = activity.pausedAtMillis > 0;
        final now = paused
            ? activity.pausedAtMillis
            : DateTime.now().millisecondsSinceEpoch;
        await _channel.invokeMethod<bool>('workoutLive', {
          'title': activity.title,
          'startedAtMillis': activity.startedAtMillis,
          'elapsedSeconds': ((now - activity.startedAtMillis) ~/ 1000).clamp(
            0,
            8640000,
          ),
          'completedSets': activity.completedSets,
          'totalSets': activity.totalSets,
          'paused': paused,
        });
      } on PlatformException {
        // Live status is optional. A platform failure cannot interrupt a workout.
      } on MissingPluginException {
        // The current platform build may not provide a live status surface.
      }
    });
    return _updates;
  }

  _WorkoutActivity? _activity(Json? draft) {
    if (draft == null || integer(draft['date']) <= 0) return null;
    final sets = rows(draft['entries']).expand((entry) => rows(entry['sets']));
    var total = 0;
    var completed = 0;
    for (final set in sets) {
      total++;
      if (set['complete'] == true) completed++;
    }
    final name = draft['name'];
    final title = name is String ? name.trim() : '';
    return (
      title: title.isEmpty ? 'Workout session' : title,
      startedAtMillis: integer(draft['date']) + integer(draft['pausedMillis']),
      pausedAtMillis: integer(draft['pausedAt']),
      completedSets: completed,
      totalSets: total,
    );
  }
}
