import 'cardio_data.dart';
import 'models.dart';

enum MotionChange { none, pause, resume }

/// Requires fresh, accurate fixes. Missing GPS is never treated as a stop.
class CardioMotion {
  Json? previous, anchor;
  int? stillSince, movingSince;
  int movingFixes = 0;
  void reset() {
    previous = anchor = null;
    stillSince = movingSince = null;
    movingFixes = 0;
  }

  MotionChange observe(Json fix, String activity, {required bool paused}) {
    if (!validFix(fix) || number(fix['accuracy']) > 20) {
      reset();
      return MotionChange.none;
    }
    final time = integer(fix['time']), old = previous;
    if (old != null && time <= integer(old['time'])) return MotionChange.none;
    if (old == null || time - integer(old['time']) > 8000) {
      reset();
      previous = anchor = copyJson(fix);
      stillSince = time;
      return MotionChange.none;
    }
    final seconds = (time - integer(old['time'])) / 1000;
    final distance = gpsDistance(old, fix);
    final limit = activity == 'Cycling'
        ? 40
        : activity == 'Running'
        ? 12
        : 6;
    if (distance / seconds > limit) {
      reset();
      return MotionChange.none;
    }
    final accuracy = number(fix['accuracy']);
    final threshold = activity == 'Cycling' ? 1.2 : .6;
    final speed = number(fix['speed'], -1),
        speedError = number(fix['speedAccuracy'], -1);
    final trustedSpeed =
        speed >= 0 && speed <= limit && speedError > 0 && speedError <= 1;
    final movingByStep =
        distance >= (accuracy * 2).clamp(6, 40) &&
        distance / seconds >= threshold;
    final movingByAnchor =
        anchor != null &&
        gpsDistance(anchor!, fix) >= (accuracy * 2).clamp(8, 40);
    final moving =
        movingByStep || movingByAnchor || (trustedSpeed && speed >= threshold);
    final still =
        !moving &&
        (!trustedSpeed || speed <= (activity == 'Cycling' ? .5 : .25));
    previous = copyJson(fix);
    if (moving) {
      stillSince = null;
      if (!paused) anchor = copyJson(fix);
      movingSince ??= integer(old['time']);
      movingFixes++;
      if (paused && movingFixes >= 2 && time - movingSince! >= 4000) {
        reset();
        return MotionChange.resume;
      }
    } else {
      movingSince = null;
      movingFixes = 0;
      if (still) {
        stillSince ??= integer(old['time']);
        anchor ??= copyJson(old);
        if (!paused && time - stillSince! >= 15000) {
          reset();
          return MotionChange.pause;
        }
      } else {
        stillSince = null;
        anchor = copyJson(fix);
      }
    }
    return MotionChange.none;
  }
}
