import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/achievements.dart';
import 'package:myroutine/cloud_records.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

void main() {
  test(
    'offline routines and saved routes round trip, while drafts stay local',
    () {
      final store = RoutineStore();
      store.data['routines'] = {
        '1': {'name': 'Monday', 'entries': []},
      };
      store.data['workouts'] = [
        {
          'id': 7,
          'cardio': {
            'points': [
              {'lat': 12.0, 'lon': 77.0},
            ],
          },
        },
      ];
      store.data['draft'] = {'name': 'Unfinished workout'};
      store.data['cardioDraft'] = {'activity': 'Running'};
      final records = syncRecords(store.data);
      expect(
        records.keys.any((key) => key.toLowerCase().contains('draft')),
        isFalse,
      );
      expect(
        materializeSynced(store.data, records)['routines'],
        store.data['routines'],
      );
      expect(
        materializeSynced(store.data, records)['draft'],
        store.data['draft'],
      );
      expect(
        materializeSynced(store.data, records)['workouts'],
        store.data['workouts'],
      );
    },
  );

  test('conflicting routine is restored as one template across retries', () {
    final edit = {'name': 'Phone legs', 'entries': []};
    final cloud = {'name': 'Cloud legs', 'entries': []};
    final records = <String, Object?>{'routine:2': edit};
    for (var i = 0; i < 2; i++) {
      records['routine:2'] = edit;
      mergeRemote(records, 'routine:2', cloud, conflict: true);
    }
    expect(records['routine:2'], cloud);
    final template = records.entries.singleWhere(
      (e) => e.key.startsWith('template:'),
    );
    expect((template.value as Map)['name'], 'Phone legs (Conflicting edit)');
  });

  test('weekly claim IDs are counted once and named ranks retain XP', () {
    expect(
      questClaimXp(['claim_123_showup', 'claim_123_showup', 'claim_123_sets']),
      250,
    );
    final stats = TrainingStats([], questXp: 24500);
    expect(stats.level, 50);
    expect(stats.rank, 'Trailblazer');
    expect(stats.xpToNextLevel, 500);
  });

  test(
    'streak trophies backfill from past weeks and count saved GPS distance',
    () {
      final workouts = List.generate(
        13,
        (i) => <String, dynamic>{
          'date': DateTime(2024, 1, 1 + i * 7).millisecondsSinceEpoch,
          'cardio': {'activity': 'Running', 'distanceMeters': 8000},
          'entries': [
            {
              'sets': [
                {'complete': true, 'seconds': 600},
              ],
            },
          ],
        },
      );
      final result = {
        for (final t in trophies(TrainingStats(workouts))) t.id: t,
      };
      expect(result['streak13']!.progress, 13);
      expect(result['cardio100k']!.progress, 104);
      expect(result['run5k']!.progress, 8);
    },
  );
}
