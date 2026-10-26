import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/chart_data.dart';

void main() {
  Json entry({
    String mode = 'Strength',
    double weight = 60,
    int reps = 12,
    int sets = 3,
  }) => {
    'id': 1,
    'name': 'Press',
    'muscle': 'Chest',
    'mode': mode,
    'repMin': 8,
    'repMax': 12,
    'increment': 2.5,
    'bodyweight': 70,
    'sets': List.generate(
      sets,
      (_) => {...newSet(weight: weight, reps: reps), 'complete': true},
    ),
  };
  test(
    'Progression increases load only after all working sets reach upper range',
    () {
      final previous = entry(),
          planned = entry(reps: 8),
          before = copyJson(planned);
      final next = progressionSuggestion(planned, [
        {
          'entries': [previous],
        },
      ])!;
      expect(next['sets'][0]['weight'], 62.5);
      expect(next['sets'][0]['reps'], 8);
      expect(planned, before);
      previous['sets'][2]['reps'] = 11;
      expect(
        progressionSuggestion(planned, [
          {
            'entries': [previous],
          },
        ])!['sets'][0]['weight'],
        60,
      );
    },
  );
  test('High RPE and inconsistent loads do not trigger a load increase', () {
    final previous = entry();
    previous['sets'][0]['rpe'] = 10;
    expect(
      progressionSuggestion(entry(), [
        {
          'entries': [previous],
        },
      ])!['sets'][0]['weight'],
      60,
    );
    previous['sets'][1]['weight'] = 65;
    expect(
      progressionSuggestion(entry(), [
        {
          'entries': [previous],
        },
      ]),
      isNull,
    );
  });
  test('Warm-up only history does not prescribe progression', () {
    final previous = entry();
    for (final s in previous['sets']) {
      s['type'] = 'Warm-up';
    }
    expect(
      progressionSuggestion(entry(), [
        {
          'entries': [previous],
        },
      ]),
      isNull,
    );
  });
  test(
    'Assisted progression reduces assistance instead of adding external load',
    () {
      final previous = entry(mode: 'Assisted', weight: 0),
          planned = entry(mode: 'Assisted', weight: 0);
      for (final s in previous['sets']) {
        s['assistance'] = 20.0;
      }
      final next = progressionSuggestion(planned, [
        {
          'entries': [previous],
        },
      ])!;
      expect(next['sets'][0]['assistance'], 17.5);
      expect(next['sets'][0]['weight'], 0);
    },
  );
  test(
    'Modes calculate bodyweight and assisted volume without negative load',
    () {
      final body = entry(mode: 'Bodyweight', weight: 5, reps: 10, sets: 1),
          assisted = entry(mode: 'Assisted', weight: 0, reps: 10, sets: 1);
      assisted['sets'][0]['assistance'] = 20.0;
      expect(
        volume({
          'entries': [body],
        }),
        750,
      );
      expect(
        volume({
          'entries': [assisted],
        }),
        500,
      );
      assisted['sets'][0]['assistance'] = 100.0;
      expect(
        volume({
          'entries': [assisted],
        }),
        0,
      );
      expect(
        volume({
          'entries': [entry(mode: 'Timed')],
        }),
        0,
      );
    },
  );
  test('Timed and cardio completions require useful values but no reps', () {
    final timed = entry(mode: 'Timed', weight: 0, reps: 0, sets: 1);
    expect(() => validateEntries([timed], saved: true), throwsFormatException);
    timed['sets'][0]['seconds'] = 45;
    expect(() => validateEntries([timed], saved: true), returnsNormally);
    final cardio = entry(mode: 'Cardio', weight: 0, reps: 0, sets: 1);
    expect(() => validateEntries([cardio], saved: true), throwsFormatException);
    cardio['sets'][0]['distance'] = 2.4;
    expect(() => validateEntries([cardio], saved: true), returnsNormally);
  });
  test('Supersets finish every movement in a round before resting', () {
    final a = entry(sets: 2)..['superset'] = 'A',
        b = entry(sets: 2)
          ..['id'] = 2
          ..['name'] = 'Row'
          ..['superset'] = 'A';
    b['sets'][0]['complete'] = false;
    expect(nextSupersetEntry([a, b], 0, 0)!['name'], 'Row');
    b['sets'][0]['complete'] = true;
    expect(nextSupersetEntry([a, b], 1, 0), isNull);
    a['sets'][1]['complete'] = false;
    expect(nextSupersetEntry([a, b], 1, 1)!['name'], 'Press');
  });
  test(
    'Bodyweight charts show latest daily check-in without invented zero days',
    () {
      final checks = [
        {'date': DateTime(2026, 10, 10, 8).millisecondsSinceEpoch, 'kg': 70},
        {'date': DateTime(2026, 10, 10, 20).millisecondsSinceEpoch, 'kg': 71},
        {'date': DateTime(2026, 9, 1).millisecondsSinceEpoch, 'kg': 75},
      ];
      final samples = trendSamples(
        workouts: [],
        bodyweights: checks,
        metric: 'bodyweight',
        now: DateTime(2026, 10, 12),
        days: 7,
      );
      expect(samples.length, 1);
      expect(samples.single.value, 71);
      expect(samples.single.date, DateTime(2026, 10, 10));
    },
  );
  test(
    'Year consistency totals preserve sessions and exclude future dates',
    () {
      final sessions = [
        for (final day in [1, 3, 5, 20])
          {
            'date': DateTime(2026, 10, day).millisecondsSinceEpoch,
            'entries': [entry(sets: 1)],
          },
      ];
      final samples = trendSamples(
        workouts: sessions,
        metric: 'consistency',
        now: DateTime(2026, 10, 12),
        days: 365,
      );
      expect(samples.fold<double>(0, (v, s) => v + s.value), 3);
    },
  );
  test('Legacy bodyweight dates keep their original check-in day', () {
    expect(parseLegacyDate('15 Sep 2026'), DateTime(2026, 9, 15));
    expect(parseLegacyDate('31 Feb 2026'), isNull);
  });
}
