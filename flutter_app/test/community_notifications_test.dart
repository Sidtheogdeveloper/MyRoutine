import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/community_notifications.dart';
import 'package:myroutine/community_social.dart';
import 'package:myroutine/store.dart';

void main() {
  testWidgets(
    'An invalidation refreshes Community activity alongside replies',
    (tester) async {
      final store = RoutineStore();
      final changes = StreamController<void>.broadcast();
      addTearDown(store.dispose);
      addTearDown(changes.close);
      var includeShare = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => FilledButton(
              onPressed: () => openCommunityNotifications(
                context,
                (action, [data]) async => switch (action) {
                  'notification_list' => {
                    'notifications': [if (includeShare) _share],
                  },
                  'thread_notifications' => {
                    'notifications': [
                      {
                        'id': 'reply',
                        'kind': 'reply',
                        'handle': 'alex',
                        'created_at': '2026-11-30T12:00:00Z',
                        'preview': 'Nice training session',
                      },
                    ],
                  },
                  _ => throw StateError(action),
                },
                store,
                changes: changes.stream,
              ),
              child: const Text('Open activity'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open activity'));
      await tester.pumpAndSettle();
      expect(find.text('@alex replied to you'), findsOneWidget);
      expect(find.text('@frank shared a workout'), findsNothing);
      includeShare = true;
      changes.add(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      final shared = find.text('@frank shared a workout');
      final reply = find.text('@alex replied to you');
      expect(shared, findsOneWidget);
      expect(
        tester.getTopLeft(shared).dy,
        lessThan(tester.getTopLeft(reply).dy),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('A tapped notification opens exactly the shared routine', (
    tester,
  ) async {
    final store = RoutineStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () => openCommunityNotifications(
              context,
              (action, [data]) async {
                switch (action) {
                  case 'notification_list':
                  case 'thread_notifications':
                    return {};
                  case 'notification_read':
                    expect(data, {'id': '17'});
                    return {'notification': _share};
                  case 'open_template':
                    expect(data, {'template': 'routine'});
                    return {
                      'id': 'routine',
                      'title': 'Strength Day',
                      'entries': [],
                    };
                  default:
                    fail('Unexpected action: $action');
                }
              },
              store,
              notificationId: '17',
            ),
            child: const Text('Open push'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open push'));
    await tester.pumpAndSettle();
    expect(find.text('Strength Day'), findsOneWidget);
    expect(find.text('Save to templates'), findsOneWidget);
  });

  testWidgets('Post alerts can be changed for an individual person', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityPostAlertButton(
            member: 'member-frank',
            handle: 'frank',
            action: (action, [data]) async {
              switch (action) {
                case 'post_alert_preference':
                  expect(data, {'member': 'member-frank'});
                  return {'eligible': true, 'enabled': false};
                case 'set_post_alert_preference':
                  expect(data, {'member': 'member-frank', 'enabled': true});
                  return {'eligible': true, 'enabled': true};
                default:
                  fail('Unexpected action: $action');
              }
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Turn on post alerts for @frank'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn off post alerts for @frank'), findsOneWidget);
  });
}

const _share = {
  'id': '17',
  'kind': 'routine_share',
  'actor': {'id': 'member-frank', 'handle': 'frank', 'name': 'Frank'},
  'target': 'routine',
  'body': 'Strength Day',
  'at': '2026-11-30T13:00:00Z',
};
