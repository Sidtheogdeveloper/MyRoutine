import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/assistant_routine.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

class _Store extends RoutineStore {
  Json? saved;
  @override
  Future<void> saveTemplate(Json template) async {
    saved = copyJson(template);
  }
}

_Store _catalogStore() => _Store()
  ..exercises = [
    {
      'id': 1,
      'name': 'Plank',
      'equipment': 'Bodyweight',
      'type': 'Isometric',
      'muscle': 'Core',
    },
    {
      'id': 2,
      'name': 'Dead Bug',
      'equipment': 'Bodyweight',
      'type': 'Compound',
      'muscle': 'Core',
    },
    {
      'id': 3,
      'name': 'Dumbbell Bench Press',
      'equipment': 'Dumbbell;Bench',
      'muscle': 'Chest',
    },
  ];

void main() {
  test('Only catalog movements are accepted; targets are bounded and metadata local', () {
    final store = _catalogStore();
    addTearDown(store.dispose);
    final result = validateAssistantRoutine(store, {
      'name': 'Core',
      'items': [
        {'exerciseId': 1, 'name': 'Fake', 'sets': 100, 'seconds': 1000},
        {'exerciseId': 1, 'sets': 1},
        {'exerciseId': 999, 'sets': 1},
        {'exerciseId': 2, 'sets': -1, 'reps': double.infinity},
      ],
    });
    final entries = rows(result['entries']);
    expect(entries.length, 2);
    expect(entries.first['name'], 'Plank');
    expect(entries.first['mode'], 'Timed');
    expect(rows(entries.first['sets']).length, 5);
    expect(rows(entries.first['sets']).first['seconds'], 120);
    expect(entries.last['mode'], 'Bodyweight');
    expect(rows(entries.last['sets']).first['reps'], 10);
    expect(rows(entries.last['sets']).first['complete'], false);
    validateEntries(entries);
    expect(store.saved, isNull);
    expect(result['validationNote'], isNotNull);
    expect(
      validateAssistantRoutine(store, {
        'items': [
          {'exerciseId': -1},
        ],
      })['clarify'],
      isNotNull,
    );
  });

  test(
    'Offline core plan is grounded and general goals require online generation',
    () {
      final store = _catalogStore();
      addTearDown(store.dispose);
      final result = offlineAssistantRoutine(store, 'make an abs routine');
      expect(rows(result['entries']).map((e) => e['id']), [2, 1]);
      expect(result['finding'], contains('fixed starting plan'));
      expect(
        offlineAssistantRoutine(store, 'build a leg workout')['clarify'],
        contains('Connect'),
      );
      expect(store.saved, isNull);
    },
  );

  test(
    'Catalog selection ranks relevant movements before the 150 choice cap',
    () {
      final store = _catalogStore();
      addTearDown(store.dispose);
      store.exercises.insertAll(
        0,
        List.generate(
          200,
          (i) => {
            'id': 1000 + i,
            'name': 'Other $i',
            'equipment': 'Machine',
            'muscle': 'Legs',
          },
        ),
      );
      final selected = assistantRoutineChoices(
        store,
        'core plank',
        'Any equipment',
      );
      expect(selected.length, 150);
      expect(selected.map((e) => e['id']), contains(1));
      final noGear = assistantRoutineChoices(store, 'core', 'Bodyweight');
      expect(noGear.map((e) => e['id']), containsAll([1, 2]));
      expect(noGear.map((e) => e['id']), isNot(contains(3)));
    },
  );

  testWidgets(
    'Offline creation, review editing and explicit save leave data untouched until approved',
    (tester) async {
      final store = _catalogStore();
      addTearDown(store.dispose);
      Json? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await createAssistantRoutine(
                    context,
                    store,
                    '10 minute abs routine without equipment',
                  );
                },
                child: const Text('Generate'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      expect(result?['minutes'], 10);
      expect(store.saved, isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: AssistantRoutineResult(
                  store: store,
                  response: result!,
                  request: 'abs routine',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Increase sets for Dead Bug'));
      await tester.tap(find.byTooltip('Increase sets for Dead Bug'));
      await tester.pump();
      expect(store.saved, isNull);
      await tester.ensureVisible(find.text('Save workout template'));
      await tester.tap(find.text('Save workout template'));
      await tester.pumpAndSettle();
      expect(rows(rows(store.saved!['entries']).first['sets']).length, 2);
      expect(find.text('Saved in workout templates'), findsOneWidget);
    },
  );
}
