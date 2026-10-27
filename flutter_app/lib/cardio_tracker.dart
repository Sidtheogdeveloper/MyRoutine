import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'cardio_data.dart';
import 'models.dart';
import 'store.dart';
import 'training_features.dart';

abstract class CardioVoice {
  Future<void> speak(String text);
  Future<void> stop();
}

class PhoneCardioVoice implements CardioVoice {
  @override
  Future<void> speak(String text) async {
    final accepted = await RoutineStore.channel.invokeMethod<bool>('speak', {
      'text': text,
    });
    if (accepted != true) throw StateError('Speech was unavailable.');
  }

  @override
  Future<void> stop() => RoutineStore.channel.invokeMethod('stopSpeech');
}

abstract class CardioLocation {
  Future<void> authorize();
  Stream<Json> positions(String activity);
}

class PhoneCardioLocation implements CardioLocation {
  @override
  Future<void> authorize() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Turn on location services, then tap Start or Resume.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw StateError(
        'Location access is blocked. Open App settings and allow precise location while using MyRoutine.',
      );
    }
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      throw StateError('Allow location access to record a cardio route.');
    }
    if (await Geolocator.getLocationAccuracy() ==
        LocationAccuracyStatus.reduced) {
      throw StateError(
        'Enable precise location in App settings for accurate distance tracking.',
      );
    }
    if (Platform.isAndroid) {
      await RoutineStore.channel.invokeMethod<bool>('cardioNotifications');
    }
  }

  @override
  Stream<Json> positions(String activity) {
    final LocationSettings settings = Platform.isAndroid
        ? AndroidSettings(
            // Use Android's location manager without a Google location-settings dialog.
            forceLocationManager: true,
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 3,
            intervalDuration: const Duration(seconds: 2),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationChannelName: 'Cardio GPS tracking',
              notificationIcon: AndroidResource(
                name: 'ic_launcher_monochrome',
                defType: 'drawable',
              ),
              setOngoing: true,
              notificationTitle: 'MyRoutine · Cardio recording',
              notificationText:
                  'Your route is being recorded. Tap to open MyRoutine.',
              enableWakeLock: true,
            ),
          )
        : AppleSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 3,
            activityType: ActivityType.fitness,
            pauseLocationUpdatesAutomatically: false,
            showBackgroundLocationIndicator: true,
            allowBackgroundLocationUpdates: true,
          );
    return Geolocator.getPositionStream(locationSettings: settings).map(
      (p) => {
        'lat': p.latitude,
        'lon': p.longitude,
        'accuracy': p.accuracy,
        'time': p.timestamp.millisecondsSinceEpoch,
      },
    );
  }
}

class CardioTracker extends ChangeNotifier {
  CardioTracker(
    this.store, {
    CardioLocation? location,
    CardioVoice? voice,
    DateTime Function()? now,
  }) : location = location ?? PhoneCardioLocation(),
       voice = voice ?? PhoneCardioVoice(),
       now = now ?? DateTime.now {
    _restore();
    store.addListener(_storeChanged);
  }
  final RoutineStore store;
  final CardioLocation location;
  final CardioVoice voice;
  final DateTime Function() now;
  CardioTrack? track;
  String selectedActivity = 'Running';
  String? error;
  String? audioWarning;
  Future<void> testAudio() => _speak('MyRoutine audio cues are ready.');
  Json get preferences => Map<String, dynamic>.from(
    track?.data ?? store.data['cardioPreferences'] ?? {},
  );
  Future<void> configure(Json value) async {
    validateCardioPreferences(value);
    await store.update('cardioPreferences', copyJson(value));
    if (track != null) {
      track!.data.addAll(value);
      track!.data['goalDistanceAnnounced'] = false;
      track!.data['goalTimeAnnounced'] = false;
      await _persist();
    }
    if (value['audioCues'] != true) {
      try {
        await voice.stop();
      } catch (_) {}
    }
    _changed();
  }

  Future<void> _speak(String text) async {
    try {
      await voice.speak(text);
    } catch (_) {
      audioWarning =
          'Audio cues are unavailable. Check your device speech settings.';
      _changed();
    }
  }

  void _cues() {
    if (!running || track == null) return;
    final d = track!.data, messages = <String>[];
    final km = (track!.meters / 1000).floor(), five = elapsedMillis ~/ 300000;
    if (km > integer(d['lastCueKm']) || five > integer(d['lastCueFiveMin'])) {
      d['lastCueKm'] = km;
      d['lastCueFiveMin'] = five;
      final pace = cardioPace(track!.meters, elapsedMillis);
      messages.add(
        '${(track!.meters / 1000).toStringAsFixed(2)} kilometres. ${elapsedMillis ~/ 60000} minutes. '
        '${track!.activity == 'Cycling'
            ? 'Average speed ${(track!.meters * 3600 / elapsedMillis.clamp(1, 86400000)).toStringAsFixed(1)} kilometres per hour'
            : pace == '—'
            ? ''
            : 'Average pace ${pace.split(':')[0]} minutes ${pace.split(':')[1]} seconds per kilometre'}',
      );
    }
    if (number(d['goalMeters']) > 0 &&
        track!.meters >= number(d['goalMeters']) &&
        d['goalDistanceAnnounced'] != true) {
      d['goalDistanceAnnounced'] = true;
      messages.add('Distance goal reached. Well done.');
    }
    if (number(d['goalSeconds']) > 0 &&
        elapsedMillis >= number(d['goalSeconds']) * 1000 &&
        d['goalTimeAnnounced'] != true) {
      d['goalTimeAnnounced'] = true;
      messages.add('Time goal reached. Well done.');
    }
    if (d['audioCues'] == true && messages.isNotEmpty) {
      unawaited(_speak(messages.join('. ')));
    }
  }

  String gpsStatus = 'Ready when you are';
  bool busy = false, running = false, _disposed = false, _saving = false;
  final Stopwatch _clock = Stopwatch();
  int _baseMillis = 0, _lastWrite = 0, _recordingSince = 0;
  int? _lastFix;
  Timer? _ticker;
  StreamSubscription<Json>? _positions;
  int get elapsedMillis =>
      (_baseMillis + _clock.elapsedMilliseconds).clamp(0, 86400000);
  bool get hasSession => track != null;
  void notifyActivityChanged() => _changed();

  void _restore() {
    final draft = store.data['cardioDraft'];
    if (draft is Map) {
      track = CardioTrack.restore(Map<String, dynamic>.from(draft));
      selectedActivity = track!.activity;
      _baseMillis = track!.elapsedMillis;
      gpsStatus = 'Recovered session · paused';
    }
  }

  void _storeChanged() {
    if (track == null && store.data['cardioDraft'] != null) {
      _restore();
      _changed();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> startOrResume() async {
    if (busy || running) return;
    busy = true;
    error = null;
    _changed();
    try {
      await location.authorize();
      if (_disposed) return;
      if (track == null) {
        final settings = preferences;
        track = CardioTrack(selectedActivity, now().millisecondsSinceEpoch);
        track!.data.addAll(settings);
      }
      track!.breakSegment();
      await _persist();
      if (_disposed) return;
      _recordingSince = now().millisecondsSinceEpoch;
      _lastFix = null;
      running = true;
      _clock.start();
      gpsStatus = 'Finding GPS · head outdoors';
      _positions = location
          .positions(track!.activity)
          .listen(
            _onFix,
            onError: (Object e) {
              unawaited(_locationFailed(e));
            },
            onDone: () {
              if (running) unawaited(_locationFailed('GPS updates stopped.'));
            },
          );
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        _cues();
        if (elapsedMillis >= 86400000) {
          unawaited(
            _locationFailed('24-hour limit reached. Save this session.'),
          );
          return;
        }
        if (now().millisecondsSinceEpoch - (_lastFix ?? _recordingSince) >
            15000) {
          gpsStatus = 'Weak GPS · distance waiting for a reliable fix';
        }
        if (_clock.elapsedMilliseconds - _lastWrite >= 5000 && !_saving) {
          _lastWrite = _clock.elapsedMilliseconds;
          unawaited(_checkpoint());
        }
        _changed();
      });
    } catch (e) {
      if (running) await _stop();
      error = '$e'.replaceFirst('Bad state: ', '');
    } finally {
      busy = false;
      _changed();
    }
  }

  void _onFix(Json fix) {
    if (!running) return;
    final time = integer(fix['time']), current = now().millisecondsSinceEpoch;
    // Do not record a cached point from before this recording segment.
    if (time < _recordingSince ||
        time > current + 5000 ||
        current - time > 15000) {
      return;
    }
    final accepted = track!.addFix({...fix, 'elapsedMillis': elapsedMillis});
    track!.data['elapsedMillis'] = elapsedMillis;
    _cues();
    if (validFix(fix) && number(fix['accuracy']) <= 30) {
      _lastFix = current;
      gpsStatus = 'GPS connected · ±${number(fix['accuracy']).round()} m';
    } else if (number(fix['accuracy']) > 30) {
      gpsStatus = 'Weak GPS · waiting for better accuracy';
    }
    if (accepted && track!.points.length >= 200000) {
      unawaited(
        _locationFailed(
          'Route limit reached. Save this session and start a new one.',
        ),
      );
    }
    _changed();
  }

  Future<void> _checkpoint() async {
    _saving = true;
    try {
      await _persist();
    } catch (e) {
      await _stop();
      error = 'Recording paused because progress could not be saved: $e';
      _changed();
    } finally {
      _saving = false;
    }
  }

  Future<void> _persist() async {
    if (track == null) return;
    track!.data['elapsedMillis'] = elapsedMillis;
    await store.update('cardioDraft', copyJson(track!.data));
  }

  Future<void> _stop() async {
    running = false;
    gpsStatus = 'Paused · GPS stopped';
    _clock.stop();
    _baseMillis = elapsedMillis;
    _clock.reset();
    _lastWrite = 0;
    _ticker?.cancel();
    final subscription = _positions;
    _positions = null;
    await subscription?.cancel();
    unawaited(voice.stop().catchError((Object _) {}));
    track?.breakSegment();
  }

  Future<void> _locationFailed(Object e) async {
    if (!running) return;
    await _stop();
    error = 'GPS recording paused: $e. Check location access and resume.';
    try {
      await _persist();
    } catch (_) {
      error = '$error Progress could not be saved.';
    }
    _changed();
  }

  Future<void> pause() async {
    if (busy || !running) return;
    busy = true;
    try {
      await _stop();
      gpsStatus = 'Paused · GPS stopped';
      await _persist();
    } catch (e) {
      error = 'Could not save progress: $e';
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<Json?> finish() async {
    if (busy || track == null) return null;
    busy = true;
    error = null;
    try {
      await _stop();
      track!.data['elapsedMillis'] = elapsedMillis;
      final workout = await store.finishCardio(track!.data);
      _reset();
      return workout;
    } catch (e) {
      error = 'Could not finish: $e';
      return null;
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> discard() async {
    if (busy) return;
    busy = true;
    try {
      await _stop();
      await store.update('cardioDraft', null);
      _reset();
    } catch (e) {
      error = 'Could not discard: $e';
    } finally {
      busy = false;
      _changed();
    }
  }

  void _reset() {
    track = null;
    _baseMillis = 0;
    _clock.reset();
    gpsStatus = 'Ready when you are';
    error = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(voice.stop().catchError((Object _) {}));
    store.removeListener(_storeChanged);
    _ticker?.cancel();
    _clock.stop();
    unawaited(_positions?.cancel());
    super.dispose();
  }
}
