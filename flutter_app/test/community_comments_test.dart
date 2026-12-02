import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/community_comments.dart';
import 'package:myroutine/community_social.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

void main() {
  testWidgets('Replies keep their parent and muting updates the thread', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () => openPostThread(context, (action, [data]) async {
              switch (action) {
                case 'thread_list':
                  return {
                    'muted': false,
                    'comments': data?['root'] == null
                        ? [_comment('root', 'Try a shorter run.')]
                        : [],
                  };
                case 'thread_add':
                  expect(data, {
                    'post': 'post',
                    'body': 'Thanks @alex',
                    'reply_to': 'root',
                  });
                  return {'comment': _comment('reply', 'Thanks @alex')};
                case 'thread_mute':
                  expect(data, {'post': 'post', 'muted': true});
                  return {'muted': true};
                default:
                  fail('Unexpected action: $action');
              }
            }, {'id': 'post', 'caption': 'Running questions'}),
            child: const Text('Open comments'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open comments'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(find.text('Replying to @alex'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Thanks @alex');
    await tester.tap(find.byTooltip('Post reply'));
    await tester.pumpAndSettle();
    expect(find.text('Thanks @alex'), findsOneWidget);
    await tester.tap(find.byTooltip('Mute thread'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unmute thread'), findsOneWidget);
  });

  testWidgets('A notification opens its exact comment in the thread', (
    tester,
  ) async {
    final notice = {
      'id': 'notification',
      'kind': 'mention',
      'handle': 'alex',
      'preview': 'A useful tip',
      'post': 'post',
      'caption': 'Running questions',
      'comment': 'focused',
      'root': 'root',
    };
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () =>
                openThreadNotifications(context, (action, [data]) async {
                  switch (action) {
                    case 'thread_notifications':
                      return {
                        'notifications': [notice],
                      };
                    case 'thread_notification_read':
                      expect(data, {'notification': 'notification'});
                      opened = true;
                      return {'notification': notice};
                    case 'thread_list':
                      expect(data, {
                        'post': 'post',
                        'root': 'root',
                        'focus': 'focused',
                      });
                      return {
                        'muted': false,
                        'comments': [],
                        'focus': _comment('focused', 'A useful tip'),
                      };
                    default:
                      fail('Unexpected action: $action');
                  }
                }),
            child: const Text('Open notifications'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('@alex mentioned you'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(find.text('Replies'), findsOneWidget);
    expect(find.text('A useful tip'), findsOneWidget);
  });

  testWidgets('Follow requests are accessible from Community notifications', (
    tester,
  ) async {
    final pending = [
      {'id': 'one', 'handle': 'alex', 'name': 'Alex'},
      {'id': 'two', 'handle': 'sam', 'name': 'Sam'},
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () =>
                openThreadNotifications(context, (action, [data]) async {
                  switch (action) {
                    case 'thread_notifications':
                      return {};
                    case 'follow_requests':
                      return {'requests': List.of(pending)};
                    case 'approve_follow':
                      expect(data, {'member': 'one'});
                      pending.removeAt(0);
                      return {};
                    case 'decline_follow':
                      expect(data, {'member': 'two'});
                      pending.clear();
                      return {};
                    default:
                      fail('Unexpected action: $action');
                  }
                }),
            child: const Text('Open notifications'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Follow requests'));
    await tester.pumpAndSettle();
    expect(find.text('@alex'), findsOneWidget);
    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();
    expect(find.text('@alex'), findsNothing);
    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    expect(find.text('No pending follow requests.'), findsOneWidget);
  });

  testWidgets('All posting actions live under the Community plus button', (
    tester,
  ) async {
    final store = RoutineStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunitySocial(
            action: (_, [_]) async => {},
            state: const {
              'profile': {'id': 'owner', 'name': 'Owner', 'handle': 'owner'},
            },
            store: store,
            reload: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Post template'), findsNothing);
    expect(find.text('Share workout results'), findsNothing);
    await tester.tap(find.byTooltip('Create in Community'));
    await tester.pumpAndSettle();
    expect(find.text('Post template'), findsOneWidget);
    expect(find.text('Share workout results'), findsOneWidget);
    await tester.tap(find.text('Create post'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });
}

Json _comment(String id, String body) => {
  'id': id,
  'body': body,
  'handle': 'alex',
  'reply_count': 0,
  'own': false,
};
