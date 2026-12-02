import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/ranked_search.dart';
import 'package:myroutine/training_features.dart';

void main() {
  const cableFly = {
    'id': 1,
    'name': 'Cable Fly',
    'muscle': 'Chest',
    'equipment': 'Cable',
  };
  const dumbbellPress = {
    'id': 2,
    'name': 'Incline Press',
    'muscle': 'Upper Chest',
    'equipment': 'Dumbbell',
  };
  const catalog = <Json>[cableFly, dumbbellPress];

  test('Prefixes, wildcards and alternatives rank useful matches first', () {
    final partial = RankedSearch('pla');
    expect(partial.score('Plank'), greaterThan(partial.score('Airplane')));
    expect(
      partial.score('Plank'),
      greaterThan(partial.score('Core circuit', 'Plank')),
    );
    expect(partial.score('Bench press'), 0);
    final wildcard = RankedSearch('pla.*|pecs');
    expect(wildcard.score('Plank'), greaterThan(wildcard.score('Airplane')));
    expect(
      wildcard.score('Cable Fly', exerciseSearchText(cableFly)),
      greaterThan(0),
    );
    expect(RankedSearch('dumbbell chest').score('Dumbbell row', 'Back'), 0);
  });

  test('History and templates can search by catalog muscle and equipment', () {
    final templates = <Json>[
      {
        'name': 'Upper body',
        'entries': [
          {'id': 2, 'name': 'Incline Press'},
        ],
      },
      {
        'name': 'Cable session',
        'entries': [
          {'id': 1, 'name': 'Cable Fly'},
        ],
      },
      {'name': 'Chest'},
    ];
    final workouts = [
      for (final (index, item) in templates.indexed)
        {...item, 'date': DateTime(2026, 10, index + 1).millisecondsSinceEpoch},
    ];
    final byChest = workoutSearch(workouts, 'chest', catalog: catalog);
    expect(byChest.map((entry) => entry['name']), [
      'Chest',
      'Upper body',
      'Cable session',
    ]);
    expect(
      searchWorkoutTemplates(
        templates,
        RankedSearch('dumbbell workout'),
        catalog,
      ).single['name'],
      'Upper body',
    );
    expect(
      searchWorkoutTemplates(
        templates,
        RankedSearch('pecs'),
        catalog,
      ).map((entry) => entry['name']),
      ['Chest', 'Upper body', 'Cable session'],
    );
    expect(
      workoutSearch(workouts, 'dumbbell cable', catalog: catalog),
      isEmpty,
    );
  });
}
