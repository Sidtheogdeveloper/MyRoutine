import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'cardio_data.dart';
import 'models.dart';
import 'store.dart';
import 'training_features.dart';
import 'cardio_motion.dart';
import 'cardio_live.dart';
import 'cardio_steps.dart';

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
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 2),
          )
        : AppleSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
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
        'speed': p.speed,
        'speedAccuracy': p.speedAccuracy,
      },
    );
  }
}

class CardioTracker extends ChangeNotifier {
  CardioTracker(
    this.store, {
    CardioLocation? location,
    CardioVoice? voice,
    CardioLive? live,
    CardioSteps? steps,
    this.onOpen,
    DateTime Function()? now,
  }) : location = location ?? PhoneCardioLocation(),
       voice = voice ?? PhoneCardioVoice(),
       live = live ?? PhoneCardioLive(),
       steps = steps ?? PhoneCardioSteps(),
       now = now ?? DateTime.now {
    _restore();
    store.addListener(_storeChanged);
    _actions = this.live.actions.listen(
      _handleAction,
      onError: (Object _) {
        liveWarning = 'Notification controls are unavailable. Open Cardio to control recording.';
        _changed();
      },
    );
    unawaited(_clearLive());
  }
  final RoutineStore store;
  final CardioLocation location;
  final CardioVoice voice;
  final CardioLive live;
  final CardioSteps steps;
  CardioTrack? _stepTrack;
  int _stepsBeforeSegment = 0;
  int _stepGeneration = 0;
  bool _readingSteps = false;
  bool stepCountingUnavailable = false;
  final VoidCallback? onOpen;
  final motion = CardioMotion();
  StreamSubscription<Json>? _actions;
  Future<void> _liveWrites = Future.value();
  bool autoPaused = false;
  DateTime? _autoPauseStarted;
  bool get autoPauseEnabled => preferences['autoPause'] != false;
  String? liveWarning;
  String get phase => !running
      ? 'paused'
      : autoPaused
      ? 'autoPaused'
      : 'recording';
  String get sessionKey => '${track?.data['startedAt'] ?? ''}';
  Future<void> _publishLive({bool start = false}) {
    if (track == null) return Future.value();
    final key = sessionKey;
    final state = <String, dynamic>{
      'sessionKey': key,
      'activity': track!.activity,
      'phase': phase,
      'elapsedMillis': elapsedMillis,
      'distanceMeters': track!.meters,
      'updatedAt': now().millisecondsSinceEpoch,
      'monitoring': running,
    };
    final next = _liveWrites.catchError((Object _) {}).then((_) async {
      if (_disposed || sessionKey != key) return;
      try {
        final visible = await live.publish(state, start: start);
        liveWarning = visible ? null : 'Enable notifications or Live Activities in device settings to see live cardio stats.';
      } catch (e) {
        liveWarning = 'Live cardio display is unavailable: $e';
        if (start) rethrow;
      }
    });
    _liveWrites = next;
    return next;
  }

  Future<void> _clearLive() {
    final next = _liveWrites.catchError((Object _) {}).then((_) async {
      try {
        await live.clear();
      } catch (_) {}
    });
    _liveWrites = next;
    return next;
  }

  Future<void> _handleAction(Json event) async {
    if (_disposed) return;
    if (event['action'] == 'open') {
      onOpen?.call();
      return;
    }
    if (busy ||
        track == null ||
        event['sessionKey'] != sessionKey ||
        event['phase'] != phase) {
      return;
    }
    switch (event['action']) {
      case 'pause':
        await pause();
      case 'resume':
        onOpen?.call();
        if (autoPaused) {
          await resumeAutoPause();
        } else {
          await startOrResume();
        }
      case 'finish':
        await finish();
    }
  }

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
      if (!autoPauseEnabled && autoPaused) await resumeAutoPause();
      motion.reset();
      await _persist();
      await _publishLive();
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
    if (!running || autoPaused || track == null) return;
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
  int _baseMillis = 0, _checkpointTicks = 0, _recordingSince = 0;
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
      final currentTrack = track!;
      final onFoot = currentTrack.activity != 'Cycling';
      final canCountSteps = onFoot && await steps.start();
      stepCountingUnavailable = onFoot && !canCountSteps;
      if (canCountSteps) {
        if (_disposed) {
          await steps.stop();
          return;
        }
        _stepTrack = currentTrack;
        _stepsBeforeSegment = integer(currentTrack.data['steps']);
      }
      if (_disposed) return;
      _recordingSince = now().millisecondsSinceEpoch;
      _lastFix = null;
      running = true;
      autoPaused = false;
      motion.reset();
      _clock.start();
      await _publishLive(start: true);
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
        unawaited(_readSteps());
        _cues();
        if (elapsedMillis >= 86400000) {
          unawaited(
            _locationFailed('24-hour limit reached. Save this session.'),
          );
          return;
        }
        if (now().millisecondsSinceEpoch - (_lastFix ?? _recordingSince) >
            15000) {
          gpsStatus = autoPaused
              ? 'Auto-paused · GPS weak; waiting for movement'
              : 'Weak GPS · distance waiting for a reliable fix';
        }
        _checkpointTicks++;
        if (_checkpointTicks >= 5 && !_saving) {
          _checkpointTicks = 0;
          unawaited(_checkpoint());
        }
        _changed();
      });
    } catch (e) {
      if (running) await _stop();
      error = '$e'.replaceFirst('Bad state: ', '');
      await _publishLive();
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
    if (autoPauseEnabled) {
      final change = motion.observe(fix, track!.activity, paused: autoPaused);
      if (change == MotionChange.pause) {
        _freezeClock();
        autoPaused = true;
        _autoPauseStarted = now();
        track!.breakSegment();
        track!.data['autoPauseCount'] =
            integer(track!.data['autoPauseCount']) + 1;
        gpsStatus = 'Auto-paused · move to resume';
        unawaited(_checkpoint());
        _changed();
        return;
      }
      if (change == MotionChange.resume) {
        _resumeMotion();
      }
    }
    if (autoPaused) {
      if (validFix(fix) && number(fix['accuracy']) <= 20) _lastFix = current;
      gpsStatus = 'Auto-paused · move to resume';
      _changed();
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
      await _publishLive();
    } catch (e) {
      await _stop();
      error = 'Recording paused because progress could not be saved: $e';
      await _publishLive();
      _changed();
    } finally {
      _saving = false;
    }
  }

  Future<void> _persist() async {
    if (track == null) return;
    _captureAutoPausedTime();
    track!.data['elapsedMillis'] = elapsedMillis;
    await store.update('cardioDraft', copyJson(track!.data));
  }

  Future<void> _stop() async {
    _captureAutoPausedTime();
    _autoPauseStarted = null;
    running = false;
    autoPaused = false;
    motion.reset();
    gpsStatus = 'Paused · GPS stopped';
    _freezeClock();
    _checkpointTicks = 0;
    _ticker?.cancel();
    final subscription = _positions;
    _positions = null;
    final stepTrack = _stepTrack;
    _stepTrack = null;
    _stepGeneration++;
    final finalSteps = stepTrack == null ? null : steps.stop();
    await subscription?.cancel();
    if (stepTrack != null) _saveSteps(stepTrack, await finalSteps);
    unawaited(voice.stop().catchError((Object _) {}));
    track?.breakSegment();
  }

  Future<void> _readSteps() async {
    final stepTrack = _stepTrack;
    if (_readingSteps || stepTrack == null || stepCountingUnavailable) return;
    final generation = _stepGeneration;
    _readingSteps = true;
    try {
      final count = await steps.read();
      if (_stepGeneration == generation && running) {
        if (count == -1) {
          stepCountingUnavailable = true;
          _changed();
        } else {
          _saveSteps(stepTrack, count);
        }
      }
    } finally {
      _readingSteps = false;
    }
  }

  void _saveSteps(CardioTrack currentTrack, int? segmentSteps) {
    if (segmentSteps == null || segmentSteps < 0) return;
    final total = (_stepsBeforeSegment + segmentSteps).clamp(0, 1000000);
    if (total >= integer(currentTrack.data['steps'])) {
      currentTrack.data['steps'] = total;
    }
  }

  void _freezeClock() {
    _clock.stop();
    _baseMillis = elapsedMillis;
    _clock.reset();
    _checkpointTicks = 0;
  }

  void _resumeMotion() {
    _captureAutoPausedTime();
    _autoPauseStarted = null;
    autoPaused = false;
    motion.reset();
    track?.breakSegment();
    _clock.start();
    gpsStatus = 'GPS connected · recording resumed';
    unawaited(_publishLive());
  }

  void _captureAutoPausedTime() {
    final started = _autoPauseStarted;
    final currentTrack = track;
    if (started == null || currentTrack == null) return;
    final timestamp = now();
    if (timestamp.isBefore(started)) return;
    _autoPauseStarted = timestamp;
    // Old tracks with auto-pauses have no reliable duration to build on.
    if (!currentTrack.data.containsKey('autoPausedMillis')) return;
    currentTrack.data['autoPausedMillis'] =
        (integer(currentTrack.data['autoPausedMillis']) +
                timestamp.difference(started).inMilliseconds)
            .clamp(0, 86400000);
  }

  Future<void> resumeAutoPause() async {
    if (!running || !autoPaused || busy) return;
    _resumeMotion();
    await _checkpoint();
    _changed();
  }

  Future<void> _locationFailed(Object e) async {
    if (!running) return;
    await _stop();
    error = 'GPS recording paused: $e. Check location access and resume.';
    try {
      await _persist();
      await _publishLive();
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
      await _publishLive();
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
      await _clearLive();
      _reset();
      return workout;
    } catch (e) {
      error = 'Could not finish: $e';
      await _publishLive();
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
      await _clearLive();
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
    stepCountingUnavailable = false;
    error = null;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_stepTrack != null) unawaited(steps.stop());
    _stepTrack = null;
    _stepGeneration++;
    unawaited(_actions?.cancel());
    unawaited(_clearLive());
    unawaited(voice.stop().catchError((Object _) {}));
    store.removeListener(_storeChanged);
    _ticker?.cancel();
    _clock.stop();
    unawaited(_positions?.cancel());
    super.dispose();
  }
}
