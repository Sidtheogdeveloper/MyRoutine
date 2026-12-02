import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/community_sharing.dart';
import 'package:myroutine/community_social.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

class _TemplateStore extends RoutineStore {
  @override
  Future<void> save() async {}
}

void main() {
  testWidgets(
    'Community search ranks results across categories and opens a post',
    (tester) async {
      final store = _TemplateStore();
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommunitySocial(
              action: (action, [data]) async {
                if (action == 'search_community') {
                  expect(data?['query'], 'pla');
                  return {
                    'gyms': [
                      {
                        'id': 'gym',
                        'name': 'Planet Gym',
                        'location': 'Downtown',
                        'rank': 40,
                      },
                    ],
                    'posts': [
                      {
                        'id': 'post-1',
                        'caption': 'Plank practice',
                        'handle': 'alex',
                        'rank': 90,
                      },
                    ],
                  };
                }
                if (action == 'open_post') {
                  expect(data, {'post': 'post-1'});
                  return {
                    'posts': [_post('Plank practice')],
                  };
                }
                return {};
              },
              state: {
                'profile': {
                  'id': 'tester',
                  'name': 'Tester',
                  'handle': 'tester',
                },
              },
              store: store,
              reload: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search Community'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Pla');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Planet Gym'), findsOneWidget);
      expect(find.text('Verified gym · Downtown'), findsOneWidget);
      final postFinder = find.text('Plank practice');
      expect(
        tester.getTopLeft(postFinder).dy,
        lessThan(tester.getTopLeft(find.text('Planet Gym')).dy),
      );
      await tester.tap(postFinder);
      await tester.pumpAndSettle();
      expect(find.text('Post'), findsOneWidget);
      expect(find.byTooltip('Unlike post'), findsOneWidget);
    },
  );

  testWidgets('The profile opens liked posts and unliking removes a post', (
    tester,
  ) async {
    final store = _TemplateStore();
    addTearDown(store.dispose);
    var likes = 0;
    var feeds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunitySocial(
            action: (action, [data]) async {
              switch (action) {
                case 'liked_posts':
                  expect(data, isEmpty);
                  likes++;
                  return {
                    'posts': [_post('Favorite workout')],
                  };
                case 'react_post':
                  expect(data, {'post': 'post-1', 'liked': false});
                  return {'liked': false, 'likes': 0};
                case 'result_cards':
                  return {};
                case 'result_followers':
                  return {
                    'profiles': [
                      {
                        'id': 'friend',
                        'name': 'Test Friend',
                        'handle': 'friend',
                      },
                    ],
                  };
                case 'feed':
                  feeds++;
                  return {};
                default:
                  fail('Unexpected action: $action');
              }
            },
            state: {
              'profile': {
                'id': 'tester',
                'name': 'Tester',
                'handle': 'tester',
                'bio': 'Weekend lifter',
              },
            },
            store: store,
            reload: () async {},
            profileOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Weekend lifter'), findsOneWidget);
    await tester.tap(find.text('Followers'));
    await tester.pumpAndSettle();
    expect(find.text('Test Friend'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liked posts'));
    await tester.pumpAndSettle();
    expect(likes, 1);
    expect(find.byTooltip('Unlike post'), findsOneWidget);
    await tester.tap(find.byTooltip('Unlike post'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unlike post'), findsNothing);
    expect(find.text('Posts you like appear here.'), findsOneWidget);
    final beforeReturn = feeds;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Liked posts'), findsOneWidget);
    expect(feeds, greaterThan(beforeReturn));
  });

  testWidgets('A received workout saves once as a reusable local template', (
    tester,
  ) async {
    final store = _TemplateStore();
    addTearDown(store.dispose);
    store.data['profile'] = {'weightKg': 68};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => previewSharedTemplate(
                context,
                (action, [data]) async {
                  expect(action, 'open_template');
                  expect(data?['template'], 'share-id');
                  return {
                    'title': 'Received workout',
                    'entries': [
                      {
                        'id': 10,
                        'name': 'Custom push-up',
                        'mode': 'Bodyweight',
                        'sets': [
                          {'reps': 8, 'weight': 0, 'complete': false},
                        ],
                      },
                    ],
                  };
                },
                store,
                'share-id',
              ),
              child: const Text('Open shared workout'),
            ),
          ),
        ),
      ),
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      await tester.tap(find.text('Open shared workout'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save to templates'));
      await tester.pumpAndSettle();
    }
    final template = rows(store.data['templates']).single;
    final exercise = rows(template['entries']).single;
    expect(template['name'], 'Received workout');
    expect(exercise['bodyweight'], 68);
    expect(integer(exercise['id']), isNegative);
    expect(rows(exercise['sets']).single['reps'], 8);
  });

  testWidgets('Follow back works from a profile opened in Followers', (
    tester,
  ) async {
    final store = _TemplateStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunitySocial(
            action: (action, [data]) async => switch (action) {
              'result_followers' => {
                'profiles': [
                  {'id': 'friend', 'name': 'Sam', 'handle': 'sam'},
                ],
              },
              'follow_status' => {
                'relationship': {'following': null, 'follows_you': true},
              },
              'follow' => {
                'relationship': {'following': true, 'follows_you': true},
              },
              _ => {},
            },
            state: const {
              'profile': {'id': 'tester', 'name': 'Tester', 'handle': 'tester'},
            },
            store: store,
            reload: () async {},
            profileOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Followers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Follow back'));
    await tester.pumpAndSettle();
    expect(find.text('Following'), findsOneWidget);
  });

  testWidgets('Following a private author from their post shows Requested', (
    tester,
  ) async {
    final store = _TemplateStore();
    addTearDown(store.dispose);
    var followed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunitySocial(
            action: (action, [data]) async {
              if (action == 'feed') {
                return {
                  'posts': [
                    {
                      ..._post('Private profile post'),
                      'relationship': {'following': null, 'follows_you': true},
                    },
                  ],
                };
              }
              if (action == 'follow') {
                expect(data, {'member': 'another-user', 'handle': 'alex'});
                followed = true;
                return {
                  'relationship': {'following': false, 'follows_you': true},
                };
              }
              return {};
            },
            state: const {
              'profile': {'id': 'tester', 'name': 'Tester', 'handle': 'tester'},
            },
            store: store,
            reload: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Follow back'));
    await tester.pumpAndSettle();
    expect(followed, isTrue);
    expect(find.text('Requested'), findsOneWidget);
  });
}

Json _post(String caption) => {
  'id': 'post-1',
  'author': 'another-user',
  'name': 'Alex',
  'handle': 'alex',
  'created_at': '2026-11-24T15:00:00Z',
  'caption': caption,
  'liked': true,
  'likes': 1,
};
