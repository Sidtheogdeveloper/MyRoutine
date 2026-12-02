import 'dart:math' as math;

import 'models.dart';
import 'training_features.dart';

const cardioActivities = ['Running', 'Walking', 'Cycling', 'Hiking'];

double gpsDistance(Json a, Json b) {
  double rad(dynamic v) => number(v) * math.pi / 180;
  final lat1 = rad(a['lat']), lat2 = rad(b['lat']);
  final dlat = lat2 - lat1, dlon = rad(b['lon']) - rad(a['lon']);
  final h =
      math.pow(math.sin(dlat / 2), 2) +
      math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dlon / 2), 2);
  return 6371000 * 2 * math.asin(math.sqrt(h.clamp(0, 1)));
}

/// A segment boundary prevents drawing or counting movement during a pause/gap.
class CardioTrack {
  CardioTrack(String activity, int startedAt)
    : data = {
        'activity': activity,
        'startedAt': startedAt,
        'elapsedMillis': 0,
        'autoPausedMillis': 0,
        'distanceMeters': 0.0,
        'segment': 0,
        'points': <Json>[],
      };
  CardioTrack.restore(Json value) : data = copyJson(value) {
    validateCardio(data);
    breakSegment();
  }
  final Json data;
  List<Json> get points => (data['points'] as List).cast<Json>();
  double get meters => number(data['distanceMeters']);
  int get elapsedMillis => integer(data['elapsedMillis']);
  String get activity => '${data['activity']}';
  void breakSegment() => data['segment'] = integer(data['segment']) + 1;

  bool addFix(Json fix) {
    if (!validFix(fix) || number(fix['accuracy']) > 30) {
      breakSegment();
      return false;
    }
    final previous = points.lastOrNull;
    final point = {...fix, 'segment': integer(data['segment'])};
    if (previous != null) {
      final seconds = (integer(fix['time']) - integer(previous['time'])) / 1000;
      if (seconds <= 0) return false;
      final distance = gpsDistance(previous, point);
      final speedLimit = activity == 'Cycling'
          ? 40
          : activity == 'Running'
          ? 12
          : 6;
      if (seconds > 30) {
        breakSegment();
        point['segment'] = integer(data['segment']);
      } else if (previous['segment'] == point['segment']) {
        // Ignore stationary jitter, stale points, and impossible GPS jumps.
        if (distance / seconds > speedLimit) {
          breakSegment();
          return false;
        }
        if (distance <
            math.max(
              3,
              math.max(number(fix['accuracy']), number(previous['accuracy'])) *
                  .5,
            )) {
          return false;
        }
        data['distanceMeters'] = meters + distance;
      }
    }
    point['distanceMeters'] = meters;
    (data['points'] as List).add(point);
    return true;
  }
}

bool validFix(Json p) =>
    p['lat'] is num &&
    number(p['lat']).isFinite &&
    number(p['lat']).abs() <= 90 &&
    p['lon'] is num &&
    number(p['lon']).isFinite &&
    number(p['lon']).abs() <= 180 &&
    p['accuracy'] is num &&
    number(p['accuracy']).isFinite &&
    number(p['accuracy']) >= 0 &&
    p['time'] is int &&
    integer(p['time']) >= 0;

void validateCardio(dynamic value) {
  if (value is! Map) throw const FormatException('Invalid GPS session.');
  final c = Map<String, dynamic>.from(value);
  validateCardioPreferences(c);
  if (c['steps'] != null &&
      (c['steps'] is! int ||
          integer(c['steps']) < 0 ||
          integer(c['steps']) > 1000000)) {
    throw const FormatException('Invalid cardio step count.');
  }
  if (c['autoPauseCount'] != null &&
      (c['autoPauseCount'] is! int || integer(c['autoPauseCount']) < 0)) {
    throw const FormatException('Invalid auto-pause count.');
  }
  if (c['autoPausedMillis'] != null &&
      (c['autoPausedMillis'] is! int ||
          integer(c['autoPausedMillis']) < 0 ||
          integer(c['autoPausedMillis']) > 86400000)) {
    throw const FormatException('Invalid auto-paused time.');
  }
  for (final key in ['lastCueKm', 'lastCueFiveMin']) {
    if (c[key] != null &&
        (c[key] is! int || integer(c[key]) < 0 || integer(c[key]) > 1000)) {
      throw const FormatException('Invalid audio cue checkpoint.');
    }
  }
  for (final key in ['goalDistanceAnnounced', 'goalTimeAnnounced']) {
    if (c[key] != null && c[key] is! bool) {
      throw const FormatException('Invalid goal checkpoint.');
    }
  }
  bool finite(dynamic n, double max) =>
      n is num && n.isFinite && n >= 0 && n <= max;
  if (!cardioActivities.contains(c['activity']) ||
      !finite(c['startedAt'], 8640000000000000) ||
      !finite(c['elapsedMillis'], 86400000) ||
      !finite(c['distanceMeters'], 1000000) ||
      c['segment'] is! int ||
      integer(c['segment']) < 0 ||
      c['points'] is! List ||
      (c['points'] as List).length > 200000) {
    throw const FormatException('Invalid GPS session values.');
  }
  var lastTime = -1, lastSegment = -1;
  var lastElapsed = 0.0, lastDistance = 0.0;
  for (final raw in c['points'] as List) {
    if (raw is! Map) throw const FormatException('Invalid GPS route.');
    final p = Map<String, dynamic>.from(raw);
    if (p['elapsedMillis'] != null) {
      if (!finite(p['elapsedMillis'], number(c['elapsedMillis'])) ||
          !finite(p['distanceMeters'], number(c['distanceMeters'])) ||
          number(p['elapsedMillis']) < lastElapsed ||
          number(p['distanceMeters']) < lastDistance) {
        throw const FormatException('Invalid GPS split sample.');
      }
      lastElapsed = number(p['elapsedMillis']);
      lastDistance = number(p['distanceMeters']);
    }
    if (!validFix(p) ||
        p['segment'] is! int ||
        integer(p['segment']) < lastSegment ||
        integer(p['segment']) > integer(c['segment']) ||
        integer(p['time']) <= lastTime) {
      throw const FormatException('Invalid GPS route point.');
    }
    lastTime = integer(p['time']);
    lastSegment = integer(p['segment']);
  }
}

String cardioTime(int millis) {
  final s = millis ~/ 1000;
  return '${s ~/ 3600 > 0 ? '${s ~/ 3600}:' : ''}${(s ~/ 60 % 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

String cardioPace(double meters, int millis) {
  if (meters < 20 || millis <= 0) return '—';
  final seconds = (millis / meters).round();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
