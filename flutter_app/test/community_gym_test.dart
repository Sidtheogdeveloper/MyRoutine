import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/community_gym.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

void main() {
  testWidgets('Approving a gym refreshes the review queue without an error', (
    tester,
  ) async {
    final store = RoutineStore();
    addTearDown(store.dispose);
    var approved = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityGym(
            action: (action, [data]) async {
              if (action == 'review_gym') {
                expect(data?['gym'], 'test-gym');
                approved = true;
                return {};
              }
              expect(action, 'review_queue');
              return {
                'gyms': [
                  {
                    'id': 'test-gym',
                    'name': 'Test gym',
                    'location': 'Test location',
                    'status': approved ? 'approved' : 'pending',
                  },
                ],
              };
            },
            state: {'reviewer': true},
            subject: 'reviewer',
            store: store,
            reload: () async {},
            startWorkout: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review dashboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test gym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verify gym'));
    await tester.pumpAndSettle();
    expect(find.text('Test location · approved'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A member joins only after accepting the history disclosure', (
    tester,
  ) async {
    final store = RoutineStore();
    addTearDown(store.dispose);
    final calls = <String>[];
    var reloads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityGym(
            action: (action, [data]) async {
              calls.add(action);
              if (action == 'invite_preview') {
                return {'gym': 'Pilot Fitness', 'role': 'member'};
              }
              expect(action, 'join_gym');
              expect(data?['accepted'], true);
              return {};
            },
            state: {
              'profile': {'handle': 'sam'},
            },
            subject: 'sam',
            store: store,
            reload: () async {
              reloads++;
            },
            startWorkout: (_, _) async {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('Join with code'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      '01234567-89ab-cdef-abcd-0123456789ab',
    );
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Assigned trainers can see workout summaries'),
      findsOneWidget,
    );
    expect(calls, ['invite_preview']);
    await tester.tap(find.text('Agree and join'));
    await tester.pumpAndSettle();
    expect(calls, ['invite_preview', 'join_gym']);
    expect(reloads, 1);
  });

  testWidgets('The offline routine belongs to the signed-in member', (
    tester,
  ) async {
    final store = RoutineStore();
    addTearDown(store.dispose);
    store.data['communityGymRoutines'] = {
      'alice': {
        'first': {
          'title': 'Strength with Alice',
          'gymName': 'Pilot Fitness',
          'entries': <Json>[
            {'id': 1, 'name': 'Squat', 'sets': <Json>[]},
          ],
        },
      },
    };
    String? started;
    Widget app(String subject) => MaterialApp(
      home: Scaffold(
        body: GymRoutineTile(
          key: ValueKey(subject),
          action: (_, [data]) async =>
              throw StateError('Unexpected online request'),
          subject: subject,
          store: store,
          online: false,
          startWorkout: (name, entries) async {
            started = name;
            expect(entries.single['name'], 'Squat');
          },
        ),
      ),
    );

    await tester.pumpWidget(app('bob'));
    expect(find.text('Strength with Alice'), findsNothing);
    await tester.pumpWidget(app('alice'));
    expect(find.textContaining('Saved on this phone'), findsOneWidget);
    await tester.tap(find.text('Strength with Alice'));
    expect(started, 'Strength with Alice');
  });
}
