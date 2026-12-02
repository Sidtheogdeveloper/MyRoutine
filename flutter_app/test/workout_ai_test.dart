import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/ai_features.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/workout_ai.dart';

const choices = [
  {
    'id': 7,
    'name': 'Barbell Bench Press',
    'mode': 'Strength',
    'pattern': 'Push',
  },
  {'id': 8, 'name': 'Plank', 'mode': 'Timed', 'pattern': 'Core'},
  {'id': 9, 'name': 'Push-up', 'mode': 'Bodyweight', 'pattern': 'Push'},
  {'id': 10, 'name': 'Assisted Pull-up', 'mode': 'Assisted', 'pattern': 'Pull'},
  {'id': 11, 'name': 'Treadmill', 'mode': 'Cardio', 'pattern': 'Cardio'},
];

Json question(String text) => {
  'text': text,
  'choices': choices,
  'today': '2026-11-15',
};
Json set(String text) =>
    workoutAdvice('set', {'text': text, 'choices': choices});

void main() {
  test(
    'Creating a new workout stays separate from adapting today’s routine',
    () {
      expect(
        coachIntent(
          'How to train for my abs to get a six pack and give me a routine for that',
        ),
        'createRoutine',
      );
      expect(
        coachIntent('Build a 30-minute training plan for home'),
        'createRoutine',
      );
      expect(
        coachIntent('Can you adapt my existing routine for dumbbells?'),
        'routine',
      );
      expect(
        coachIntent('What was my heaviest bench press last month?'),
        isNull,
      );
    },
  );
  test('definition and advice questions use the model explanation path', () {
    expect(
      coachKnowledgeQuestion('What does RPE mean in one sentence?'),
      isTrue,
    );
    expect(
      coachKnowledgeQuestion('How should I time rest between heavy sets?'),
      isTrue,
    );
    expect(
      coachKnowledgeQuestion('What does my latest run pace mean?'),
      isFalse,
    );
    expect(
      coachKnowledgeQuestion('What RPE did I record last month?'),
      isFalse,
    );
  });

  test(
    'history derives time, set count, workload and pace from saved data',
    () {
      final date = DateTime(2026, 11, 14).millisecondsSinceEpoch;
      final store = RoutineStore()
        ..data['workouts'] = [
          {
            'date': date,
            'duration': 1200,
            'entries': [
              {
                'id': 7,
                'name': 'Barbell Bench Press',
                'sets': [
                  {'weight': 50, 'reps': 5, 'complete': true},
                  {
                    'weight': 20,
                    'reps': 8,
                    'complete': true,
                    'type': 'Warm-up',
                  },
                ],
              },
            ],
          },
          {
            'date': date,
            'duration': 1500,
            'cardio': {
              'activity': 'Running',
              'distanceMeters': 5000,
              'elapsedMillis': 1500000,
            },
          },
        ];
      addTearDown(store.dispose);
      String answer(String text) => queryWorkoutHistory(
        store,
        workoutAdvice('history', question(text)),
      ).answer;
      expect(
        answer('Total lifting volume over the past 7 days'),
        'Recorded lifting volume: 250.0 kg',
      );
      expect(
        answer('How many sets did I log last 7 days?'),
        '1 completed set excluding warm-ups',
      );
      expect(answer('Total training time last 7 days'), 'Recorded time: 45:00');
      expect(
        answer('Average running pace last 7 days'),
        'Average running pace: 5:00/km',
      );
    },
  );

  test('history parses a calendar week, relative and explicit dates', () {
    final query = workoutAdvice('history', question('List sessions last week'));
    expect(query['start'], '2026-11-02');
    expect(query['end'], '2026-11-08');
    expect(
      workoutAdvice(
        'history',
        question('Heaviest bench press this month'),
      )['exerciseId'],
      7,
    );
    expect(
      workoutAdvice('history', question('Longest plank'))['metric'],
      'maxHold',
    );
    expect(
      workoutAdvice(
        'history',
        question('List workouts on 2026-02-30'),
      )['clarify'],
      isNotNull,
    );
    expect(
      workoutAdvice('history', question('List workouts for snatch'))['clarify'],
      isNotNull,
    );
  });

  test(
    'history counts distinct training days and includes saved GPS workouts',
    () {
      final monday = weekStart(DateTime.now());
      Json session(int days, int hour) => {
        'date': DateTime(
          monday.year,
          monday.month,
          monday.day + days,
          hour,
        ).millisecondsSinceEpoch,
        'entries': [
          {
            'sets': [
              {'complete': true},
            ],
          },
        ],
      };
      final store = RoutineStore()
        ..data['workouts'] = [
          session(0, 10),
          session(-1, 10),
          session(-1, 20),
          session(-10, 10),
          {
            ...session(-14, 10),
            'entries': [],
            'cardio': {'activity': 'Running', 'distanceMeters': 5000},
          },
          session(-15, 10),
        ];
      addTearDown(store.dispose);
      final comparison = workoutAdvice(
        'history',
        question('Compare training days last week with the week before'),
      );
      final result = queryWorkoutHistory(store, comparison);
      expect(
        result.answer,
        '1 training day last week and 2 training days the week before.',
      );
      expect(result.matches, hasLength(4));
      final distance = workoutAdvice(
        'history',
        question('Total running distance'),
      );
      expect(
        queryWorkoutHistory(store, distance).answer,
        'Total distance: 5.00 km',
      );
    },
  );

  test(
    'set preview understands strength, timed, bodyweight, assisted and cardio',
    () {
      expect(set('Bench press 60 kg × 8')['load'], 60);
      expect(set('Bench press 60 kg x 8')['reps'], 8);
      expect(set('Plank for 1 minute 20 seconds')['seconds'], 80);
      expect(set('Plank for one minute twenty seconds')['seconds'], 80);
      expect(set('Push-up 12 reps')['reps'], 12);
      expect(set('Assisted pull-up 6 reps with 25 pounds')['assistance'], 25);
      expect(
        set('Treadmill 10 minutes and 1 mile')['distanceKm'],
        closeTo(1.609344, .000001),
      );
    },
  );

  test('set preview asks for clarification about invalid or multiple sets', () {
    expect(set('snatch 10 kg x 8')['clarify'], isNotNull);
    expect(set('bench press 60 kg x 8 rpe 12')['clarify'], isNotNull);
    expect(set('bench press -60 kg x 8')['clarify'], isNotNull);
    expect(set('plank and bench press 60 kg x 8')['clarify'], isNotNull);
    expect(set('bench press 60 kg and 8.5 reps')['clarify'], isNotNull);
  });

  test('routine substitutes by movement and fits the time limit', () {
    final constraints = routineConstraints(
      'I have thirty minutes and only dumbbells today',
      ['Barbell', 'Dumbbell'],
      45,
      'Barbell',
    );
    expect(constraints, {'minutes': 30, 'equipment': 'Dumbbell'});
    expect(
      coachIntent('I have 30 minutes and only dumbbells today'),
      'routine',
    );
    expect(
      routineConstraints(
        '30 minutes without dumbbells',
        ['Dumbbell'],
        30,
        'Dumbbell',
      )['clarify'],
      isNotNull,
    );
    final plan = workoutAdvice('routine', {
      ...constraints,
      'minutes': 6,
      'entries': [
        {
          'index': 0,
          'id': 1,
          'name': 'Barbell bench',
          'pattern': 'Push',
          'muscle': 'Chest',
          'sets': 4,
          'mode': 'Strength',
        },
        {
          'index': 1,
          'id': 2,
          'name': 'Dumbbell row',
          'pattern': 'Pull',
          'sets': 3,
          'mode': 'Strength',
        },
        {
          'index': 2,
          'id': 3,
          'name': 'Treadmill',
          'pattern': 'Cardio',
          'mode': 'Cardio',
        },
      ],
      'choices': [
        {
          'id': 4,
          'name': 'Dumbbell bench',
          'pattern': 'Push',
          'muscle': 'Chest',
          'mode': 'Strength',
        },
        {
          'id': 5,
          'name': 'Dumbbell curl',
          'pattern': 'Curl',
          'mode': 'Strength',
        },
        {
          'id': 2,
          'name': 'Dumbbell row',
          'pattern': 'Pull',
          'sets': 3,
          'mode': 'Strength',
        },
      ],
    });
    final items = rows(plan['items']);
    expect(items.map((e) => e['exerciseId']), [4, 2]);
    expect(items.first['reason'], contains('Same movement pattern'));
    expect(items[1]['kept'], isTrue);
    expect(items.every((e) => e['sets'] == 1), isTrue);
    expect(plan['omitted'], [contains('Treadmill')]);
    expect(plan['estimatedMinutes'], lessThanOrEqualTo(6));
  });

  test(
    'weekly coach compares pace and moves the missed routine on approval',
    () async {
      final store = _CoachStore();
      addTearDown(store.dispose);
      Json strength(int day) => {
        'date': DateTime(2026, 11, day, 10).millisecondsSinceEpoch,
        'name': 'Upper',
        'entries': [
          {
            'id': 7,
            'sets': [
              {'complete': true},
            ],
          },
        ],
      };
      Json run(int day, int millis) => {
        'date': DateTime(2026, 11, day, 10).millisecondsSinceEpoch,
        'cardio': {
          'activity': 'Running',
          'distanceMeters': 5000,
          'elapsedMillis': millis,
        },
      };
      final plan = {
        'name': 'Leg day',
        'rest': false,
        'entries': [
          {'id': 20},
        ],
      };
      final rest = {'name': 'Recovery', 'rest': true, 'entries': []};
      store.data['routines'] = {'2': plan, '6': rest};
      store.data['workouts'] = [
        strength(12),
        run(11, 1500000),
        strength(9),
        strength(7),
        run(4, 1650000),
        strength(1),
      ];
      final result = workoutAdvice(
        'weekly',
        weeklyAiData(store, DateTime(2026, 11, 12, 12)),
      );
      expect(coachIntent('How did I do this week?'), 'weekly');
      expect(result['finding'], contains('3 sessions across 3 training days'));
      expect(result['finding'], contains('00:30/km faster'));
      expect(result['finding'], contains('Leg day'));
      final move = result['move'] as Json;
      expect(move['fromDay'], 2);
      expect(move['toDay'], 6);
      expect(store.routine(2), plan);
      expect(store.routine(6), rest);
      await store.moveRoutine(2, 6, move['source'], move['destination']);
      expect(store.routine(2), rest);
      expect(store.routine(6), plan);
      await expectLater(
        store.moveRoutine(2, 6, move['source'], move['destination']),
        throwsStateError,
      );
    },
  );

  test(
    'Online substitutions must match the local exercise and time constraints',
    () {
      final input = {
        'equipment': 'Dumbbell',
        'minutes': 12,
        'entries': [
          {
            'id': 1,
            'index': 0,
            'name': 'Barbell press',
            'pattern': 'Push',
            'mode': 'Strength',
            'sets': 3,
            'reps': 8,
          },
        ],
        'choices': [
          {
            'id': 4,
            'name': 'Dumbbell bench press',
            'pattern': 'Push',
            'mode': 'Strength',
          },
          {
            'id': 5,
            'name': 'Dumbbell incline press',
            'pattern': 'Push',
            'mode': 'Strength',
          },
          {
            'id': 6,
            'name': 'Dumbbell curl',
            'pattern': 'Curl',
            'mode': 'Strength',
          },
        ],
      };
      Json preview(int proposedId, int sets) => workoutAdvice('routine', {
        ...input,
        'proposal': [
          {
            'sourceIndex': 0,
            'exerciseId': proposedId,
            'sets': sets,
            'reps': 10,
          },
        ],
      });
      final accepted = rows(preview(5, 2)['items']).single;
      expect(accepted['exerciseId'], 5);
      expect(accepted['sets'], 2);
      expect(rows(preview(5, 8)['items']).single['sets'], 3);
      expect(rows(preview(6, 2)['items']).single['exerciseId'], 4);
      expect(rows(preview(99, 2)['items']).single['exerciseId'], 4);
    },
  );

  test('run recap explains pace changes, similar sessions and pause time', () {
    expect(coachIntent('Recap my last run'), 'cardio');
    final data = {
      'activity': 'Running',
      'meters': 5000,
      'activeMillis': 1500000,
      'autoPausedMillis': 42000,
      'splits': [
        {'km': 1, 'meters': 1000, 'millis': 315000},
        {'km': 2, 'meters': 1000, 'millis': 280000},
        {'km': 3, 'meters': 1000, 'millis': 330000},
        {'km': 4, 'meters': 400, 'millis': 120000},
      ],
      'comparisons': [
        {'meters': 5000, 'activeMillis': 1560000},
        {'meters': 5000, 'activeMillis': 1620000},
      ],
    };
    final result = workoutAdvice('cardio', data);
    expect(result['timing'], 'Moving time 25:00 · Auto-paused 00:42');
    expect(result['splitsNote'], contains('Km 2 sped up'));
    expect(result['splitsNote'], contains('Km 3 slowed down'));
    expect(result['splitsNote'], isNot(contains('Km 4')));
    expect(result['suggestion'], contains('2 earlier sessions'));
    expect(result['suggestion'], contains('This session was faster'));
    expect(
      workoutAdvice('cardio', {...data}..remove('autoPausedMillis'))['timing'],
      contains('Auto-paused not recorded'),
    );
  });
}

class _CoachStore extends RoutineStore {
  @override
  Future<void> save() async => notifyListeners();
}
