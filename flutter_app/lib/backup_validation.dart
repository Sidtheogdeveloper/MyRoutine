import 'models.dart';
import 'cardio_data.dart';
import 'training_features.dart';

void validateBackupData(Json data, {bool includeDrafts = true}) {
  validateTrainingSettings(data);
  bool date(dynamic value) =>
      value is num && value.isFinite && value >= 0 && value <= 8640000000000000;
  void session(Json w, {bool draft = false}) {
    if (w['cardio'] != null) validateCardio(w['cardio']);
    if (w['name'] is! String ||
        !date(w['date']) ||
        (w['notes'] != null && w['notes'] is! String)) {
      throw const FormatException('Invalid workout details.');
    }
    // Earlier versions could save isometric sets without recording a duration.
    validateEntries(w['entries'], saved: !draft, allowUnrecordedHold: !draft);
    if (!draft &&
        (w['duration'] is! num ||
            number(w['duration']) < 0 ||
            number(w['duration']) > 8640000 ||
            !number(w['duration']).isFinite)) {
      throw const FormatException('Invalid workout duration.');
    }
    if (draft) {
      for (final key in ['rest', 'pausedAt', 'pausedMillis']) {
        if (w[key] != null && !date(w[key])) {
          throw const FormatException('Invalid draft timer.');
        }
      }
    }
  }

  final ids = <int>{};
  if (includeDrafts && data['cardioDraft'] != null) {
    validateCardio(data['cardioDraft']);
  }
  for (final w in rows(data['workouts'])) {
    if (w['id'] is! num || !ids.add(integer(w['id']))) {
      throw const FormatException('Invalid or duplicate workout ID.');
    }
    session(w);
  }
  for (final r in (data['routines'] as Map).entries) {
    final day = int.tryParse('${r.key}');
    if (day == null || day < 1 || day > 7 || r.value is! Map) {
      throw const FormatException('Invalid weekly routine.');
    }
    final routine = Map<String, dynamic>.from(r.value);
    if (routine['name'] is! String || routine['rest'] is! bool) {
      throw const FormatException('Invalid routine details.');
    }
    validateEntries(routine['entries']);
  }
  if (includeDrafts && data['draft'] != null) {
    if (data['draft'] is! Map) throw const FormatException('Invalid draft.');
    session(Map<String, dynamic>.from(data['draft']), draft: true);
  }
  if (data['templates'] != null && data['templates'] is! List) {
    throw const FormatException('Invalid templates.');
  }
  final collections = data['templateCollections'];
  if (collections != null) {
    if (collections is! List || collections.length > 100) {
      throw const FormatException('Invalid template collections.');
    }
    final collectionIds = <String>{};
    for (final item in collections) {
      if (item is! Map ||
          item['id'] is! String ||
          (item['id'] as String).isEmpty ||
          !collectionIds.add(item['id'] as String) ||
          item['name'] is! String ||
          (item['name'] as String).trim().isEmpty ||
          (item['name'] as String).length > 60 ||
          item['templates'] is! List ||
          (item['templates'] as List).any((id) => id is! int)) {
        throw const FormatException('Invalid template collection.');
      }
    }
  }
  final templates = <int>{};
  for (final t in rows(data['templates'])) {
    if (t['id'] is! num ||
        !templates.add(integer(t['id'])) ||
        t['name'] is! String) {
      throw const FormatException('Invalid template.');
    }
    validateEntries(t['entries']);
  }
  if (data['progression'] != null && data['progression'] is! Map) {
    throw const FormatException('Invalid progression preferences.');
  }
  for (final p in (data['progression'] as Map? ?? {}).entries) {
    if (p.value is! Map) {
      throw const FormatException('Invalid progression preferences.');
    }
    validateEntries([
      {
        'id': 1,
        'name': 'Preferences',
        'sets': [],
        ...Map<String, dynamic>.from(p.value),
      },
    ]);
  }
  for (final w in rows(data['bodyweights'])) {
    if (!date(w['date']) ||
        w['kg'] is! num ||
        !number(w['kg']).isFinite ||
        number(w['kg']) <= 0 ||
        number(w['kg']) > 500) {
      throw const FormatException('Invalid bodyweight check-in.');
    }
  }
  if ((data['favorites'] as List).any((id) => id is! int) ||
      (data['claims'] as List).any((id) => id is! String)) {
    throw const FormatException('Invalid favorites or rewards.');
  }
  for (final amount in (data['water'] as Map).values) {
    if (amount is! int || amount < 0) {
      throw const FormatException('Invalid hydration entry.');
    }
  }
  for (final unlock in (data['unlocks'] as Map).values) {
    if (!date(unlock)) throw const FormatException('Invalid achievement date.');
  }
  if (data['catalog'] != null) {
    final catalogIds = <int>{};
    for (final e in rows(data['catalog'])) {
      if (e['id'] is! int ||
          !catalogIds.add(integer(e['id'])) ||
          e['name'] is! String ||
          e['muscle'] is! String) {
        throw const FormatException('Invalid exercise catalog.');
      }
    }
  }
}
