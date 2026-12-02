import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'package:csv/csv.dart';

import 'models.dart';
import 'achievements.dart';
import 'cloud_records.dart';
import 'backup_validation.dart';
import 'cardio_data.dart';
import 'training_features.dart';
import 'duration_fields.dart';

class RoutineStore extends ChangeNotifier {
  RoutineStore({this.databasePath, this.legacyReader});
  final String? databasePath;
  final Future<String?> Function()? legacyReader;
  static const channel = MethodChannel('com.example.myroutine/platform');
  Database? _database;
  Json data = {
    'version': 1,
    'profile': null,
    'workouts': [],
    'routines': {},
    'favorites': [],
    'bodyweights': [],
    'water': {},
    'claims': [],
    'unlocks': {},
    'questXp': 0,
    'goal': 4,
    'restSeconds': 90,
    'unit': 'kg',
    'draft': null,
    'templates': [],
    'templateCollections': [],
    'progression': {},
    'cardioDraft': null,
    'reminders': [],
    'cardioPreferences': {},
  };
  List<Json> exercises = [];
  Future<void> _writes = Future.value();
  Json cloudState = {};
  bool _featureTourPending = false;
  bool get featureTourPending => _featureTourPending;
  String? migrationWarning;
  String? reminderWarning;
  Future<void> syncReminders() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      await channel.invokeMethod('reminders', {
        'json': jsonEncode(data['reminders'] ?? []),
      });
      reminderWarning = null;
    } catch (e) {
      reminderWarning = 'Reminders could not be scheduled: $e';
    }
  }

  Future<void> saveReminders(List<Json> values) async {
    validateTrainingSettings({'reminders': values});
    if (Platform.isAndroid || Platform.isIOS) {
      if (values.any((r) => r['enabled'] == true)) {
        final allowed = await channel.invokeMethod<bool>('cardioNotifications');
        if (allowed != true) {
          throw StateError(
            'Allow notifications in your device settings to enable reminders.',
          );
        }
      }
      await channel.invokeMethod('reminders', {'json': jsonEncode(values)});
    }
    final previous = data['reminders'];
    try {
      await update('reminders', values);
      reminderWarning = null;
    } catch (_) {
      data['reminders'] = previous;
      await syncReminders();
      notifyListeners();
      rethrow;
    }
  }

  List<Json> get workouts =>
      rows(data['workouts'])
        ..sort((a, b) => integer(b['date']).compareTo(integer(a['date'])));
  Json? get profile => data['profile'] == null
      ? null
      : Map<String, dynamic>.from(data['profile']);
  Json? get draft =>
      data['draft'] == null ? null : Map<String, dynamic>.from(data['draft']);
  TrainingStats get stats =>
      TrainingStats(workouts, questXp: integer(data['questXp']));
  String get unit => '${data['unit']}';
  double displayWeight(double kg) => unit == 'lb' ? kg * 2.2046226218 : kg;
  double storedWeight(double value) =>
      unit == 'lb' ? value / 2.2046226218 : value;
  String weight(double kg) => '${displayWeight(kg).toStringAsFixed(1)} $unit';
  Json? routine(int day) => (data['routines'] as Map)['$day'] == null
      ? null
      : Map<String, dynamic>.from((data['routines'] as Map)['$day']);

  Future<void> moveRoutine(
    int from,
    int to,
    Json source,
    Json? destination,
  ) async {
    if (from == to ||
        from < 1 ||
        from > 7 ||
        to < 1 ||
        to > 7 ||
        source['rest'] == true ||
        (destination != null && destination['rest'] != true) ||
        syncHash(routine(from)) != syncHash(source) ||
        syncHash(routine(to)) != syncHash(destination)) {
      throw StateError('The weekly plan changed.');
    }
    final previous = data['routines'] as Map;
    final moved = Map<String, dynamic>.from(previous)
      ..remove('$from')
      ..['$to'] = source;
    if (destination != null) moved['$from'] = destination;
    data['routines'] = moved;
    try {
      await save();
    } catch (_) {
      if (identical(data['routines'], moved)) {
        data['routines'] = previous;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> load() async {
    final csv = await rootBundle.loadString('assets/exercises.csv');
    final parsed = const CsvToListConverter(shouldParseNumbers: false)
        .convert(csv.replaceAll('\r\n', '\n'), eol: '\n');
    exercises = parsed
        .skip(1)
        .where((r) => r.length >= 8)
        .toList()
        .asMap()
        .entries
        .map((item) {
          final r = item.value;
          return <String, dynamic>{
            'id': item.key + 1,
            'name': r[0],
            'muscle': r[1],
            'secondary': r[2],
            'pattern': r[3],
            'equipment': r[4],
            'unilateral': '${r[5]}'.toLowerCase() == 'true',
            'type': r[6],
            'difficulty': r[7],
          };
        })
        .toList();
    _database = await openDatabase(
      databasePath ?? '${await getDatabasesPath()}/myroutine_flutter.db',
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE app_state (id INTEGER PRIMARY KEY, payload TEXT NOT NULL)',
        );
      },
    );
    final saved = await _database!.query('app_state', where: 'id = 1');
    if (saved.isNotEmpty) {
      final payload = Map<String, dynamic>.from(
        jsonDecode(saved.first['payload'] as String) as Map,
      );
      cloudState = Map<String, dynamic>.from(
        payload.remove('_cloud') as Map? ?? {},
      );
      _featureTourPending = payload.remove('_featureTourPending') == true;
      data.addAll(payload);
    } else if (Platform.isAndroid || legacyReader != null) {
      final previous = copyJson(data);
      try {
        final legacy =
            await (legacyReader?.call() ??
                channel.invokeMethod<String>('legacyData'));
        if (legacy != null) {
          _importLegacy(Map<String, dynamic>.from(jsonDecode(legacy)));
        }
      } catch (e) {
        data = previous;
        migrationWarning =
            'Existing Android data could not be imported. Your original data has been kept. $e';
      }
    }
    if (migrationWarning != null) throw StateError(migrationWarning!);
    for (final check in data['bodyweights'] as List) {
      if (check['label'] is String) {
        final parsed = parseLegacyDate(check['label']);
        if (parsed != null) check['date'] = parsed.millisecondsSinceEpoch;
      }
    }
    await reconcileRest();
    await save();
    await syncReminders();
  }

  void _importLegacy(Json old) {
    final catalog = rows(old['exercises']);
    if (catalog.isNotEmpty) {
      exercises = catalog
          .map(
            (e) => <String, dynamic>{
              'id': e['id'],
              'name': e['name'],
              'muscle': e['muscleGroup'],
              'secondary': e['secondaryMuscles'],
              'pattern': e['movementPattern'],
              'equipment': e['equipment'],
              'unilateral': integer(e['unilateral']) == 1,
              'type': e['compoundOrIsolation'],
              'difficulty': e['difficulty'],
              'met': e['metValue'],
            },
          )
          .toList();
      data['catalog'] = exercises;
    }
    final profiles = rows(old['user_profile']);
    if (profiles.isNotEmpty) data['profile'] = profiles.first;
    final sets = rows(old['workout_sets']);
    data['workouts'] = rows(old['workouts']).map((w) {
      final entries = <int, Json>{};
      for (final s in sets.where((s) => s['workoutId'] == w['id'])) {
        final id = integer(s['exerciseId']);
        final e = exercise(id);
        final entry = entries.putIfAbsent(id, () => {...e, 'sets': <Json>[]});
        (entry['sets'] as List).add({
          ...newSet(
            weight: number(s['weight']),
            reps: integer(s['reps']),
            type: '${s['setType'] ?? 'Working'}',
          ),
          'rpe': number(s['rpe']),
          'complete': true,
        });
      }
      return {
        'id': w['id'],
        'name': w['name'],
        'date': w['timestamp'],
        'duration': w['durationSeconds'],
        'calories': w['caloriesBurnt'],
        'notes': w['notes'] ?? '',
        'entries': entries.values.toList(),
      };
    }).toList();
    final routineRows = rows(old['weekly_routines'])
      ..sort(
        (a, b) =>
            integer(a['effectiveFrom']).compareTo(integer(b['effectiveFrom'])),
      );
    for (final r in routineRows) {
      if (integer(r['effectiveFrom']) > DateTime.now().millisecondsSinceEpoch) {
        continue;
      }
      final planned =
          rows(old['routine_exercises'])
              .where((e) => e['routineId'] == r['id'])
              .toList()
            ..sort(
              (a, b) =>
                  integer(a['orderIndex']).compareTo(integer(b['orderIndex'])),
            );
      (data['routines'] as Map)['${r['dayOfWeek']}'] = {
        'name': r['routineName'],
        'rest': integer(r['isRestDay']) == 1,
        'entries': planned
            .map(
              (p) => {
                ...exercise(integer(p['exerciseId'])),
                'sets': List.generate(
                  integer(p['targetSets']),
                  (_) => newSet(reps: integer(p['targetReps'])),
                ),
              },
            )
            .toList(),
      };
    }
    final prefs = Map<String, dynamic>.from(old['training'] ?? {});
    for (final key in ['weeklyGoal', 'restSeconds', 'questXp']) {
      if (prefs.containsKey(key)) {
        data[key == 'weeklyGoal' ? 'goal' : key] = prefs[key];
      }
    }
    if (prefs['bodyweights'] != null) {
      data['bodyweights'] = rows(jsonDecode(prefs['bodyweights']))
          .map(
            (w) => {
              'kg': w['kg'],
              'label': w['date'],
              'date': DateTime.now().millisecondsSinceEpoch,
            },
          )
          .toList();
    }
    data['claims'] = prefs.entries
        .where((e) => e.key.startsWith('claim_') && e.value == true)
        .map((e) => e.key)
        .toList();
    data['water'] = {
      for (final e in prefs.entries.where((e) => e.key.startsWith('water_')))
        e.key.substring(6): e.value,
    };
    final favorites = prefs['favorites'];
    if (favorites is List) {
      data['favorites'] = favorites.map((id) => integer(id)).toList();
    }
    final draftJson = old['draft'];
    if (draftJson is String) {
      final d = Map<String, dynamic>.from(jsonDecode(draftJson));
      data['draft'] = {
        'name': d['name'],
        'notes': d['notes'] ?? '',
        'date': d['start'],
        'pausedAt': d['pausedAt'] ?? 0,
        'pausedMillis': d['pausedMillis'] ?? 0,
        'rest': d['rest'] ?? 0,
        'entries': rows(d['exercises'])
            .map(
              (e) => {...exercise(integer(e['id'])), 'sets': rows(e['sets'])},
            )
            .toList(),
      };
    }
  }

  Json exercise(int id) => exercises.firstWhere(
    (e) => integer(e['id']) == id,
    orElse: () => {
      'id': id,
      'name': 'Exercise $id',
      'muscle': 'Other',
      'equipment': '',
      'type': 'Compound',
    },
  );
  List<Json> get catalog =>
      rows(data['catalog']).isNotEmpty ? rows(data['catalog']) : exercises;
  Future<void> save() {
    _unlock();
    final payload = jsonEncode({
      ...data,
      '_cloud': cloudState,
      if (_featureTourPending) '_featureTourPending': true,
    });
    final next = _writes.catchError((Object _) {}).then((_) async {
      await _database!.insert('app_state', {
        'id': 1,
        'payload': payload,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _writes = next;
    notifyListeners();
    return next;
  }

  Future<void> flushWrites() => _writes;

  Future<void> applyCloud(Map<String, Object?> records, Json state) async {
    final before = data, previousState = cloudState;
    final candidate = materializeSynced(data, records);
    // Drafts are local-only and can still be incomplete while sync runs.
    validateBackupData(candidate, includeDrafts: false);
    data = candidate;
    cloudState = state;
    try {
      await save();
    } catch (_) {
      if (identical(data, candidate) && identical(cloudState, state)) {
        data = before;
        cloudState = previousState;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> updateCloudState(Json state) async {
    final previous = cloudState;
    cloudState = state;
    try {
      await save();
    } catch (_) {
      if (identical(cloudState, state)) cloudState = previous;
      rethrow;
    }
  }

  void _unlock() {
    final s = stats, unlocked = data['unlocks'] as Map;
    for (final trophy in trophies(s)) {
      if (trophy.progress >= trophy.target) {
        unlocked.putIfAbsent(
          trophy.id,
          () => DateTime.now().millisecondsSinceEpoch,
        );
      }
    }
  }

  Future<void> update(String key, dynamic value) {
    data[key] = value;
    return save();
  }

  Future<void> saveProfile(Json profile, {bool startTour = false}) async {
    final previous = data['profile'];
    final wasPending = _featureTourPending;
    if (startTour && previous == null) _featureTourPending = true;
    try {
      await update('profile', profile);
    } catch (_) {
      if (identical(data['profile'], profile)) {
        data['profile'] = previous;
        _featureTourPending = wasPending;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> finishFeatureTour() async {
    if (!_featureTourPending) return;
    _featureTourPending = false;
    try {
      await save();
    } catch (_) {
      _featureTourPending = true;
      rethrow;
    }
  }

  Json entry(Json e, {int sets = 3, int reps = 8}) {
    double load = 0;
    for (final w in workouts) {
      final matches = rows(w['entries']).where((p) => p['id'] == e['id']);
      if (matches.isNotEmpty && rows(matches.first['sets']).isNotEmpty) {
        load = number(rows(matches.first['sets']).first['weight']);
        break;
      }
    }
    return {
      ...e,
      ...Map<String, dynamic>.from(
        (data['progression'] as Map?)?['${e['id']}'] ?? {},
      ),
      'bodyweight': number(profile?['weightKg'], 70),
      'sets': List.generate(sets, (_) => newSet(weight: load, reps: reps)),
    };
  }

  Future<void> start(String name, List<Json> entries) => update('draft', {
    'name': name,
    'notes': '',
    'date': DateTime.now().millisecondsSinceEpoch,
    'pausedAt': 0,
    'pausedMillis': 0,
    'rest': 0,
    'entries': entries,
  });
  Future<void> persistDraft(Json session) => update('draft', copyJson(session));
  int elapsed(Json session) =>
      ((integer(session['pausedAt']) > 0
              ? integer(session['pausedAt'])
              : DateTime.now().millisecondsSinceEpoch) -
          integer(session['date']) -
          integer(session['pausedMillis'])) ~/
      1000;
  Future<Json> finish(Json session) async {
    final w = copyJson(session);
    for (final e in rows(w['entries'])) {
      for (final s in (e['sets'] as List)) {
        if (integer(s['holdStartedAt']) > 0 ||
            integer(s['holdElapsedMillis']) > 0) {
          stopHold(s);
        }
      }
    }
    w['entries'] = rows(w['entries'])
        .map(
          (e) => {
            ...e,
            'sets': rows(e['sets'])
                .where((s) => s['complete'] == true)
                .toList(),
          },
        )
        .where((e) => rows(e['sets']).isNotEmpty)
        .toList();
    if (setCount(w) == 0) {
      throw const FormatException(
        'Complete at least one set before finishing.',
      );
    }
    validateEntries(w['entries'], saved: true);
    w['duration'] = elapsed(session).clamp(0, 8640000);
    w['id'] = DateTime.now().microsecondsSinceEpoch;
    w['profileWeight'] = number(profile?['weightKg'], 70);
    w['calories'] = workoutCalories(w, number(w['profileWeight']));
    final previous = copyJson(data);
    (data['workouts'] as List).add(w);
    data['draft'] = null;
    try {
      await save();
    } catch (_) {
      data = previous;
      rethrow;
    }
    try {
      await cancelRest();
    } on PlatformException {
      /* The workout remains saved even if notification cleanup fails. */
    }
    return w;
  }

  Future<Json> editWorkout(Json session) async {
    final saved = copyJson(session);
    saved['entries'] = rows(saved['entries'])
        .map(
          (e) => {
            ...e,
            'sets': rows(e['sets'])
                .where((s) => s['complete'] == true)
                .toList(),
          },
        )
        .where((e) => rows(e['sets']).isNotEmpty)
        .toList();
    if (setCount(saved) == 0) {
      throw const FormatException('Keep at least one completed set.');
    }
    validateEntries(saved['entries'], saved: true);
    saved['calories'] = workoutCalories(
      saved,
      number(saved['profileWeight'], number(profile?['weightKg'], 70)),
    );
    final previous = copyJson(data);
    data['workouts'] = workouts
        .map((w) => w['id'] == saved['id'] ? saved : w)
        .toList();
    try {
      await save();
    } catch (_) {
      data = previous;
      notifyListeners();
      rethrow;
    }
    return saved;
  }

  Future<Json> finishCardio(Json track) async {
    validateCardio(track);
    final seconds = integer(track['elapsedMillis']) ~/ 1000;
    if (seconds < 1) {
      throw const FormatException('Record at least one second before saving.');
    }
    final index = cardioActivities.indexOf(track['activity']);
    final entry = <String, dynamic>{
      'id': 900000001 + index,
      'name': track['activity'],
      'type': 'Cardio',
      'mode': 'Cardio',
      'muscle': 'Cardio',
      'equipment': 'Outdoors',
      'sets': [
        {
          ...newSet(reps: 0),
          'complete': true,
          'seconds': seconds,
          'distance': number(track['distanceMeters']) / 1000,
        },
      ],
    };
    validateEntries([entry], saved: true);
    final workout = <String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch,
      'name': '${track['activity']} · GPS',
      'notes': '',
      'date': integer(track['startedAt']),
      'duration': seconds,
      'entries': [entry],
      'cardio': copyJson(track),
      'profileWeight': number(profile?['weightKg'], 70),
    };
    workout['calories'] = workoutCalories(
      workout,
      number(workout['profileWeight']),
    );
    final previous = copyJson(data);
    (data['workouts'] as List).add(workout);
    data['cardioDraft'] = null;
    try {
      await save();
    } catch (_) {
      data = previous;
      rethrow;
    }
    return workout;
  }

  Future<void> deleteWorkout(Json workout) async {
    final previous = copyJson(data);
    (data['workouts'] as List).removeWhere((w) => w['id'] == workout['id']);
    try {
      await save();
    } catch (_) {
      data = previous;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> undoDelete(Json workout) async {
    if (!workouts.any((w) => w['id'] == workout['id'])) {
      (data['workouts'] as List).add(copyJson(workout));
      await save();
    }
  }

  List<Json> prepare(List<Json> source) => source
      .map(
        (e) => {
          ...copyJson(e),
          'bodyweight': number(profile?['weightKg'], 70),
          'sets': rows(e['sets'])
              .map(
                (set) => {
                  ...set,
                  'complete': false,
                  'holdStartedAt': 0,
                  'holdElapsedMillis': 0,
                },
              )
              .toList(),
        },
      )
      .toList();
  Future<void> saveTemplate(Json template) async {
    validateEntries(template['entries']);
    final item = copyJson(template)
      ..putIfAbsent('id', () => DateTime.now().microsecondsSinceEpoch);
    final templates = rows(data['templates']);
    templates.removeWhere((t) => t['id'] == item['id']);
    templates.add(item);
    await update('templates', templates);
  }

  Future<void> reconcileRest() async {
    try {
      final native = await channel.invokeMethod<dynamic>('restState');
      if (native is Map && native['deadline'] is num && data['draft'] is Map) {
        (data['draft'] as Map)['rest'] = native['deadline'];
      }
    } on MissingPluginException {
      /* No native platform in unit tests. */
    } on PlatformException {
      /* A notification failure must not prevent access to training history. */
    }
  }

  Future<void> scheduleRest(int seconds) async {
    try {
      await channel.invokeMethod('rest', {'seconds': seconds});
    } on MissingPluginException {
      /* Test hosts have no native channel. */
    }
  }

  Future<void> cancelRest() async {
    try {
      await channel.invokeMethod('cancelRest');
    } on MissingPluginException {
      /* Test hosts have no native channel. */
    }
  }

  String backup() => jsonEncode({
    'format': 'myroutine',
    'version': 1,
    'data': {...data, 'catalog': catalog},
  });
  Future<void> restore(String text) async {
    if (data['cardioDraft'] != null) {
      throw StateError(
        'Finish or discard your cardio session before restoring a backup.',
      );
    }
    final root = jsonDecode(text);
    if (root is! Map ||
        root['format'] != 'myroutine' ||
        root['version'] != 1 ||
        root['data'] is! Map) {
      throw const FormatException('This is not a supported MyRoutine backup.');
    }
    final incoming = Map<String, dynamic>.from(root['data']);
    if (incoming['version'] != 1 ||
        !['kg', 'lb'].contains(incoming['unit']) ||
        incoming['goal'] is! int ||
        integer(incoming['goal']) < 2 ||
        integer(incoming['goal']) > 6 ||
        incoming['restSeconds'] is! int ||
        integer(incoming['restSeconds']) < 1 ||
        integer(incoming['restSeconds']) > 3600 ||
        incoming['questXp'] is! int ||
        integer(incoming['questXp']) < 0) {
      throw const FormatException('Invalid backup settings.');
    }
    final profile = incoming['profile'];
    if (profile != null &&
        (profile is! Map ||
            profile['name'] is! String ||
            profile['weightKg'] is! num ||
            !number(profile['weightKg']).isFinite ||
            number(profile['weightKg']) <= 0 ||
            number(profile['weightKg']) > 500)) {
      throw const FormatException('Invalid backup profile.');
    }
    for (final key in ['workouts', 'favorites', 'bodyweights', 'claims']) {
      if (incoming[key] is! List) throw FormatException('Invalid backup: $key');
    }
    for (final key in ['routines', 'water', 'unlocks']) {
      if (incoming[key] is! Map) throw FormatException('Invalid backup: $key');
    }
    validateBackupData(incoming);
    final previous = copyJson(data);
    data = {
      ...previous,
      ...incoming,
      'templates': incoming['templates'] ?? [],
      'progression': incoming['progression'] ?? {},
      'cardioDraft': incoming['cardioDraft'],
      'reminders': incoming['reminders'] ?? [],
      'cardioPreferences': incoming['cardioPreferences'] ?? {},
    };
    try {
      await save();
    } catch (_) {
      data = previous;
      rethrow;
    }
    notifyListeners();
    await syncReminders();
    try {
      await cancelRest();
    } on PlatformException {
      /* Restored data is durable even when native notifications are unavailable. */
    }
    final session = draft;
    if (session != null &&
        integer(session['rest']) > DateTime.now().millisecondsSinceEpoch &&
        integer(session['pausedAt']) == 0) {
      try {
        await scheduleRest(
          ((integer(session['rest']) - DateTime.now().millisecondsSinceEpoch) /
                  1000)
              .ceil()
              .clamp(1, 3600),
        );
      } on PlatformException {
        /* The restored on-screen deadline remains available. */
      }
    }
  }

  String csv() {
    final lines = <List<dynamic>>[
      [
        'workout_id',
        'date',
        'workout',
        'exercise',
        'weight_kg',
        'reps',
        'set_type',
        'rpe',
        'notes',
        'logging_mode',
        'assistance_kg',
        'session_bodyweight_kg',
        'duration_seconds',
        'distance_km',
        'superset',
      ],
    ];
    String safe(dynamic value) {
      var s = '$value';
      if (RegExp(r'^[=+@-]').hasMatch(s)) s = "'$s";
      return s;
    }

    for (final w in workouts) {
      for (final e in rows(w['entries'])) {
        for (final s in rows(e['sets'])) {
          lines.add([
            w['id'],
            DateTime.fromMillisecondsSinceEpoch(integer(w['date']))
                .toIso8601String(),
            safe(w['name']),
            safe(e['name']),
            s['weight'],
            s['reps'],
            safe(s['type']),
            s['rpe'],
            safe(w['notes'] ?? ''),
            loggingMode(e),
            number(s['assistance']),
            number(e['bodyweight']),
            integer(s['seconds']),
            number(s['distance']),
            safe(e['superset'] ?? ''),
          ]);
        }
      }
    }
    return const ListToCsvConverter().convert(lines);
  }

  Future<void> close() async {
    await _writes;
    await _database?.close();
  }
}
