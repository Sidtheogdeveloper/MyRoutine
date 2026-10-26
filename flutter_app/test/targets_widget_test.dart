import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/entry_options.dart';
import 'package:myroutine/theme.dart';

void main() {
  testWidgets('Progression requires explicit apply and supports cancel', (
    tester,
  ) async {
    final store = RoutineStore();
    final previous = {
      'id': 1,
      'name': 'Press',
      'sets': List.generate(
        3,
        (_) => {...newSet(weight: 60, reps: 12), 'complete': true},
      ),
    };
    store.data['workouts'] = [
      {
        'id': 1,
        'date': 1,
        'entries': [previous],
      },
    ];
    final Json planned = {
          'id': 1,
          'name': 'Press',
          'sets': List.generate(3, (_) => newSet(weight: 60, reps: 8)),
        },
        session = {
          'entries': [planned],
        };
    await tester.pumpWidget(
      MaterialApp(
        theme: routineTheme(),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => reviewTargets(c, store, session),
              child: const Text('Review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(session['entries'][0]['sets'][0]['weight'], 60);
    await tester.tap(find.text('Keep current targets'));
    await tester.pumpAndSettle();
    expect(session['entries'][0]['sets'][0]['weight'], 60);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply selected'));
    await tester.pumpAndSettle();
    expect(session['entries'][0]['sets'][0]['weight'], 62.5);
    expect(session['entries'][0]['sets'][0]['reps'], 8);
    expect(tester.takeException(), isNull);
  });
}
