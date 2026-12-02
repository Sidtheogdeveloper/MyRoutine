import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/community_challenge.dart';
import 'package:myroutine/models.dart';

void main() {
  testWidgets('Gym challenge asks for consent before showing progress', (
    tester,
  ) async {
    final now = DateTime.now();
    final challenge = <String, dynamic>{
      'id': 'gym-team',
      'host': 'trainer',
      'title': 'The November Crew',
      'starts_at': now.add(const Duration(days: 1)).toIso8601String(),
      'ends_at': now.add(const Duration(days: 7)).toIso8601String(),
      'metric': 'team_workouts',
      'gym_name': 'Neighborhood Gym',
      'target': 10,
    };
    var joined = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityChallenges(
            action: (String action, [Json? data]) async {
              expect(data?['challenge'], 'gym-team');
              if (action == 'accept_challenge') {
                joined = true;
                return {};
              }
              expect(action, 'challenge_status');
              return {
                'challenge': challenge,
                'server_now': now.toIso8601String(),
                'accepted': joined,
                'team_score': 3,
                'participants': [
                  {
                    'name': 'Avery',
                    'handle': 'avery',
                    'accepted': true,
                    'score': 3,
                  },
                ],
              };
            },
            state: {
              'challenges': [challenge],
            },
            subject: 'member',
            reload: () async {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('The November Crew'));
    await tester.pumpAndSettle();
    expect(find.text('Join challenge'), findsOneWidget);
    expect(find.text('3 / 10 workouts'), findsNothing);
    expect(find.text('Avery'), findsNothing);

    await tester.tap(find.text('Join challenge'));
    await tester.pumpAndSettle();
    expect(find.text('Join challenge'), findsNothing);
    expect(find.text('3 / 10 workouts'), findsOneWidget);
    expect(find.text('Avery'), findsOneWidget);
  });
}
