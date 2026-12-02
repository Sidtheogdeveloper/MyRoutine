import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/cloud_account.dart';
import 'package:myroutine/cloud_service.dart';
import 'package:myroutine/community.dart';
import 'package:myroutine/main.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

class MemoryStore extends RoutineStore {
  @override
  Future<void> save() async {
    notifyListeners();
  }
}

class SignedOutAuth implements GoTrueClient {
  @override
  User? get currentUser => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('Progress keeps trends together and opens training details', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const exercise = {
      'id': 77,
      'name': 'Dumbbell Bench Press',
      'muscle': 'Chest',
      'equipment': 'Dumbbells',
      'mode': 'Strength',
    };
    final store = MemoryStore()..exercises = [exercise];
    final date = DateTime.now();
    store.data.addAll({
      'profile': {'name': 'Sam', 'weightKg': 70, 'heightCm': 175},
      'appearance': 'light',
      'bodyweights': [
        {'date': date.millisecondsSinceEpoch, 'kg': 71.5},
      ],
      'workouts': [
        {
          'id': 1,
          'name': 'Push day',
          'date': date.millisecondsSinceEpoch,
          'duration': 1800,
          'entries': [
            {
              ...exercise,
              'sets': [
                {'reps': 8, 'weight': 20.0, 'type': 'Working'},
              ],
            },
          ],
        },
      ],
    });
    expect(setCount(store.workouts.single), 1);

    await tester.pumpWidget(RoutineApp(store: store));
    await tester.tap(find.text('Progress'));
    await tester.pumpAndSettle();
    expect(find.text('Training volume'), findsOneWidget);
    expect(find.text('Push day'), findsNothing);
    expect(find.text('Best weighted loads'), findsNothing);

    await tester.tap(find.text('Consistency'));
    await tester.pumpAndSettle();
    expect(find.text('Sessions per day'), findsOneWidget);
    final period = find.byTooltip('Chart period');
    await tester.ensureVisible(period);
    await tester.pumpAndSettle();
    await tester.tap(period);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 year'));
    await tester.pumpAndSettle();
    expect(find.text('Sessions per week'), findsOneWidget);
    final bodyweight = find.text('Bodyweight');
    await tester.ensureVisible(bodyweight);
    await tester.pumpAndSettle();
    await tester.tap(bodyweight);
    await tester.pumpAndSettle();
    expect(find.text('71.5 kg'), findsOneWidget);
    expect(find.text('1 year'), findsOneWidget);
    final progressScroll = find.descendant(
      of: find.byKey(const PageStorageKey('progress')),
      matching: find.byType(Scrollable),
    );

    final records = find.text('Records');
    await tester.scrollUntilVisible(records, -160, scrollable: progressScroll);
    await tester.tap(records);
    await tester.pumpAndSettle();
    expect(find.text('Exercise history'), findsOneWidget);
    expect(find.text('Most reps · Dumbbell Bench Press'), findsOneWidget);
    await tester.tap(find.text('Best weighted loads'));
    await tester.pumpAndSettle();
    expect(find.text('Dumbbell Bench Press'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    final breakdown = find.text('Breakdown');
    await tester.scrollUntilVisible(
      breakdown,
      -160,
      scrollable: progressScroll,
    );
    await tester.tap(breakdown);
    await tester.pumpAndSettle();
    expect(find.text('Lifetime totals'), findsOneWidget);
    expect(find.text('Chest'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    final journal = find.text('Journal');
    await tester.scrollUntilVisible(journal, -160, scrollable: progressScroll);
    await tester.tap(journal);
    await tester.pumpAndSettle();
    expect(find.text('Push day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('See all opens the full workout journal from Home', (
    tester,
  ) async {
    final store = MemoryStore();
    store.data['profile'] = {'name': 'Sam', 'weightKg': 70, 'heightCm': 175};
    store.data['workouts'] = List.generate(
      4,
      (index) => {
        'id': index + 1,
        'name': 'Saved workout ${index + 1}',
        'date': DateTime(2026, 11, 10 - index).millisecondsSinceEpoch,
        'duration': 1800,
        'entries': [],
      },
    );
    await tester.pumpWidget(RoutineApp(store: store));
    await tester.scrollUntilVisible(
      find.text('See all').hitTestable(),
      200,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.text('Workout journal'), findsOneWidget);
    expect(find.text('4 matching sessions'), findsOneWidget);
    expect(find.text('Saved workout 4'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).autofocus, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Recent sessions'), findsOneWidget);
  });

  testWidgets('Workout history answers without a cloud account', (
    tester,
  ) async {
    final store = MemoryStore();
    store.data['profile'] = {'name': 'Sam', 'weightKg': 70, 'heightCm': 175};
    await tester.pumpWidget(RoutineApp(store: store));
    await tester.tap(find.byTooltip('Workout assistant'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'List sessions last week');
    await tester.tap(find.widgetWithText(FilledButton, 'Ask'));
    await tester.pumpAndSettle();
    expect(find.text('No matching workouts.'), findsOneWidget);
  });

  testWidgets(
    'Workout assistant answers a six-pack question and saves a template only on approval',
    (tester) async {
      final store = MemoryStore()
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
        ];
      store.data['profile'] = {'name': 'Sam', 'weightKg': 70, 'heightCm': 175};
      await tester.pumpWidget(RoutineApp(store: store));
      await tester.tap(find.byTooltip('Workout assistant'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'How to train for my abs to get six pack and give me a routine for that',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Ask'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Visible abs'), findsOneWidget);
      expect(rows(store.data['templates']), isEmpty);
      final save = find.text('Save workout template');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(rows(store.data['templates']), hasLength(1));
      expect(
        rows(rows(store.data['templates']).single['entries']),
        hasLength(2),
      );
    },
  );

  testWidgets('Assistant previews an adapted workout before starting it', (
    tester,
  ) async {
    const barbell = {
      'id': 1,
      'name': 'Barbell Bench Press',
      'equipment': 'Barbell',
      'pattern': 'Horizontal Push',
      'muscle': 'Chest',
    };
    final dumbbell = {
      ...barbell,
      'id': 2,
      'name': 'Dumbbell Bench Press',
      'equipment': 'Dumbbell',
    };
    final store = MemoryStore()..exercises = [barbell, dumbbell];
    store.data['profile'] = {'name': 'Sam', 'weightKg': 70, 'heightCm': 175};
    final day = DateTime.now().weekday;
    store.data['routines'] = {
      '$day': {
        'name': 'Push day',
        'rest': false,
        'entries': [store.entry(barbell)],
      },
    };
    await tester.pumpWidget(RoutineApp(store: store));
    await tester.tap(find.byTooltip('Workout assistant'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'I have 30 minutes and only dumbbells today',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Ask'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review today’s adaptation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview adaptation'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Barbell Bench Press → Dumbbell Bench Press'),
      findsOneWidget,
    );
    expect(store.draft, isNull);

    final start = find.text('Start adapted workout');
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(store.draft?['entries'].first['id'], 2);
    expect(store.routine(day)?['entries'].first['id'], 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Appearance changes the app theme and stores the selected mode', (
    tester,
  ) async {
    final store = MemoryStore();
    store.data['profile'] = {'name': 'Sam', 'weightKg': 70, 'heightCm': 175};
    await tester.pumpWidget(RoutineApp(store: store));
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(store.data['appearance'], 'light');
    await tester.tap(find.text('Train'));
    await tester.pumpAndSettle();
    final heading = tester.element(find.text('Train with intent.'));
    expect(Theme.of(heading).brightness, Brightness.light);
  });

  testWidgets('First launch shows onboarding', (tester) async {
    await tester.pumpWidget(RoutineApp(store: MemoryStore()));
    expect(find.text('Continue offline'), findsOneWidget);
    final signIn = find.text('Sign in');
    await tester.ensureVisible(signIn);
    await tester.pumpAndSettle();
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(find.text('MyRoutine account'), findsOneWidget);
  });

  testWidgets(
    'New profiles take the tour through the live app and can replay it',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = MemoryStore();
      await tester.pumpWidget(RoutineApp(store: store));
      Future<void> tapText(String text) async {
        final target = find.text(text);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tapText('Continue offline');
      for (final (label, value) in [
        ('Name', 'Sam'),
        ('Age', '28'),
        ('Height (cm)', '175'),
        ('Bodyweight (kg)', '70'),
      ]) {
        await tester.enterText(
          find.widgetWithText(TextFormField, label),
          value,
        );
      }
      await tapText('Save profile');
      expect(find.text('Start on Home'), findsOneWidget);
      expect(store.featureTourPending, isTrue);
      await tapText('Next');
      expect(find.text('Train with intent.'), findsOneWidget);
      await tapText('Next');
      expect(find.text('Log sets and use timers'), findsOneWidget);
      await tapText('Next');
      expect(find.text('Outdoor cardio'), findsOneWidget);
      await tapText('Back');
      expect(find.text('Log sets and use timers'), findsOneWidget);
      await tapText('Next');
      await tapText('Next');
      expect(find.text('This week'), findsOneWidget);
      await tapText('Next');
      expect(find.text('Rookie'), findsOneWidget);
      if (communityEnabled) {
        await tapText('Next');
        expect(find.text('Find and follow people'), findsOneWidget);
        await tapText('Next');
        expect(find.text('Train with your gym'), findsOneWidget);
        await tapText('Next');
        expect(find.text('Join a challenge'), findsOneWidget);
      }
      await tapText('Next');
      expect(find.text('Ask the workout assistant'), findsOneWidget);
      await tapText('Next');
      await tapText('Finish tour');
      expect(find.text('Hey, Sam.'), findsOneWidget);
      expect(store.featureTourPending, isFalse);

      await tapText('You');
      await tester.scrollUntilVisible(find.text('Replay app tour'), 160);
      await tapText('Replay app tour');
      await tapText('Skip tour');
      expect(find.text('Hey, Sam.'), findsOneWidget);
      expect(store.featureTourPending, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Signup starts in the selected mode and checks password confirmation',
    (tester) async {
      final cloud = CloudService(MemoryStore())
        ..auth = SignedOutAuth()
        ..online = true;
      addTearDown(cloud.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: CloudAccountScreen(
            cloud: cloud,
            initialPage: AccountPage.signUp,
          ),
        ),
      );
      expect(find.text('Create your account.'), findsOneWidget);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'athlete@example.test');
      await tester.enterText(fields.at(1), 'sample-password');
      await tester.enterText(fields.at(2), 'different-password');
      final submit = find.widgetWithText(FilledButton, 'Create account');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Passwords do not match.'), findsOneWidget);
      final signInTab = find.text('Sign in');
      await tester.ensureVisible(signInTab);
      await tester.pumpAndSettle();
      await tester.tap(signInTab);
      await tester.pumpAndSettle();
      expect(find.text('Welcome back.'), findsOneWidget);
      expect(find.text('Confirm password'), findsNothing);
    },
  );
  testWidgets(
    'Community navigation hides and returns with the scroll direction',
    (tester) async {
      if (!communityEnabled) return;
      final store = MemoryStore();
      store.data['profile'] = {'name': 'Sam'};
      await tester.pumpWidget(RoutineApp(store: store));
      await tester.tap(find.text('Community'));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(CommunityScreen));
      final bar = find
          .ancestor(
            of: find.byType(NavigationBar),
            matching: find.byType(AnimatedAlign),
          )
          .first;
      void scroll(ScrollDirection direction) {
        UserScrollNotification(
          direction: direction,
          metrics: FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 1000,
            pixels: 160,
            viewportDimension: 450,
            axisDirection: AxisDirection.down,
            devicePixelRatio: 1,
          ),
          context: context,
        ).dispatch(context);
      }

      expect(tester.getSize(bar).height, greaterThan(0));
      scroll(ScrollDirection.reverse);
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).height, 0);
      scroll(ScrollDirection.forward);
      await tester.pumpAndSettle();
      expect(tester.getSize(bar).height, greaterThan(0));
    },
  );
  testWidgets('Five tabs keep Cardio in Train and Quests in Progress', (
    tester,
  ) async {
    final store = MemoryStore();
    store.data['profile'] = {
      'name': 'Sam',
      'weightKg': 70,
      'heightCm': 175,
      'age': 25,
      'gender': 'Other',
    };
    await tester.pumpWidget(RoutineApp(store: store));
    expect(find.text('Hey, Sam.'), findsOneWidget);
    for (final tab in [
      'Home',
      'Train',
      'Progress',
      if (communityEnabled) 'Community',
      'You',
    ]) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text('Cardio'), findsNothing);
    await tester.tap(find.text('Start Cardio'));
    await tester.pumpAndSettle();
    expect(find.text('Outdoor cardio'), findsOneWidget);
    await tester.tap(find.text('Strength'));
    await tester.pumpAndSettle();
    expect(find.text('Train with intent.'), findsOneWidget);
    await tester.tap(find.text('Cardio'));
    await tester.pumpAndSettle();
    expect(find.text('Outdoor cardio'), findsOneWidget);
    await tester.tap(find.text('Progress'));
    await tester.pumpAndSettle();
    expect(find.text('This week'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Quests'));
    await tester.pumpAndSettle();
    expect(find.text('Rookie'), findsOneWidget);
    expect(tester.takeException(), isNull);
    if (communityEnabled) {
      await tester.tap(find.text('Community'));
      await tester.pumpAndSettle();
      expect(find.text('Community'), findsNWidgets(2));
    }
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Physical profile'), 160);
    expect(find.text('Physical profile'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
