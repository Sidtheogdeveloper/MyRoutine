import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/community_api.dart';
import 'package:myroutine/community_sharing.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

Future<void> openPicker(
  WidgetTester tester,
  CommunityAction action, {
  Json? recipient,
  bool chooseWorkout = false,
}) async {
  final store = RoutineStore();
  addTearDown(store.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => shareWorkoutTemplate(
              context,
              action: action,
              store: store,
              template: chooseWorkout
                  ? null
                  : {'name': 'Push day', 'entries': []},
              recipient: recipient,
            ),
            child: const Text('Share workout'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Share workout'));
  await tester.pumpAndSettle();
}

Json people(String name, {bool eligible = true, String? reason}) => {
  'people': [
    {
      'id': 'person-$name',
      'name': name,
      'handle': name.toLowerCase(),
      'can_receive': eligible,
      'reason': reason,
    },
  ],
};

void main() {
  testWidgets('Direct private recipient is checked before choosing a workout', (
    tester,
  ) async {
    await openPicker(
      tester,
      (action, [data]) async {
        expect(action, 'search_template_recipients');
        expect(data, {'query': 'alex'});
        return people('Alex', eligible: false, reason: 'follow_required');
      },
      recipient: {'id': 'person-Alex', 'handle': 'alex'},
      chooseWorkout: true,
    );
    expect(find.textContaining('Follow this private account'), findsOneWidget);
    expect(find.text('Choose a workout'), findsNothing);
    expect(find.text('Send workout'), findsNothing);
  });

  testWidgets('Direct recipient must match the original stable identity', (
    tester,
  ) async {
    await openPicker(tester, (action, [data]) async {
      expect(action, 'search_template_recipients');
      return people('Alex');
    }, recipient: {'id': 'different-person', 'handle': 'alex'});
    expect(find.textContaining('no longer available'), findsOneWidget);
    expect(find.text('Send workout'), findsNothing);
  });

  testWidgets('Eligible direct recipient proceeds to confirmation', (
    tester,
  ) async {
    await openPicker(tester, (action, [data]) async {
      expect(action, 'search_template_recipients');
      return people('Alex');
    }, recipient: {'id': 'person-Alex', 'handle': 'alex'});
    expect(find.text('Send Push day?'), findsOneWidget);
    expect(find.text('Send workout'), findsOneWidget);
  });

  testWidgets(
    'Partial name search runs live and sends to the selected person',
    (tester) async {
      final requests = <Json>[];
      final result = Completer<Json>();
      Json? sent;
      await openPicker(tester, (action, [data]) async {
        if (action == 'search_template_recipients') {
          requests.add(data!);
          return result.future;
        }
        expect(action, 'send_template');
        sent = data;
        return {};
      });
      await tester.enterText(find.byType(TextField), '@Al');
      await tester.pump(const Duration(milliseconds: 250));
      expect(requests, isEmpty);
      await tester.pump(const Duration(milliseconds: 60));
      expect(requests, [
        {'query': 'Al'},
      ]);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      result.complete(people('Alex'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alex'));
      await tester.pumpAndSettle();
      expect(
        find.text('@alex will receive a copy in Shared with me.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Send workout'));
      await tester.pumpAndSettle();
      expect(sent?['recipient'], 'person-Alex');
    },
  );

  testWidgets('Old results cannot replace a newer query or a cleared search', (
    tester,
  ) async {
    final pending = <String, Completer<Json>>{};
    await openPicker(tester, (action, [data]) {
      expect(action, 'search_template_recipients');
      final reply = Completer<Json>();
      pending[data!['query'] as String] = reply;
      return reply.future;
    });
    await tester.enterText(find.byType(TextField), 'al');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(TextField), 'ben');
    await tester.pump(const Duration(milliseconds: 350));
    pending['ben']!.complete(people('Ben'));
    await tester.pumpAndSettle();
    expect(find.text('Ben'), findsOneWidget);
    pending['al']!.complete(people('Alex'));
    await tester.pumpAndSettle();
    expect(find.text('Ben'), findsOneWidget);
    expect(find.text('Alex'), findsNothing);
    await tester.enterText(find.byType(TextField), 'ch');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(TextField), '');
    pending['ch']!.complete(people('Chris'));
    await tester.pumpAndSettle();
    expect(find.text('Chris'), findsNothing);
    expect(
      find.text('Enter at least two letters of a name or handle.'),
      findsOneWidget,
    );
  });

  testWidgets('Ineligible private recipient explains follow approval', (
    tester,
  ) async {
    await openPicker(tester, (action, [data]) async {
      expect(action, 'search_template_recipients');
      return people('Alex', eligible: false, reason: 'follow_pending');
    });
    await tester.enterText(find.byType(TextField), 'alex');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Waiting for this person to approve'),
      findsOneWidget,
    );
    final tile = tester.widget<ListTile>(find.widgetWithText(ListTile, 'Alex'));
    expect(tile.enabled, isFalse);
    expect(tile.onTap, isNull);
    expect(find.text('Send workout'), findsNothing);
  });

  testWidgets('Search errors can retry and empty results are shown', (
    tester,
  ) async {
    var attempts = 0;
    await openPicker(tester, (action, [data]) async {
      expect(action, 'search_template_recipients');
      attempts++;
      if (attempts == 1) throw StateError('Connect to the internet to search.');
      return {'people': <Json>[]};
    });
    await tester.enterText(find.byType(TextField), 'al');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Connect to the internet to search.'), findsOneWidget);
    await tester.tap(find.text('Retry search'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('No matching people.'), findsOneWidget);
  });
}
