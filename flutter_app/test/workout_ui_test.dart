import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/theme.dart';
import 'package:myroutine/workout.dart';
import 'package:myroutine/workout_rows.dart';

class UiStore extends RoutineStore {
  @override
  Future<void> save() async {
    notifyListeners();
  }
}

Json exercise({String mode = 'Strength'}) => {
  'id': 1,
  'name': 'Barbell Bench Press',
  'muscle': 'Chest',
  'equipment': 'Barbell',
  'mode': mode,
  'bodyweight': 70,
  'sets': List.generate(3, (_) => newSet(weight: 57, reps: 8)),
};
Future<void> card(
  WidgetTester tester,
  Json e,
  UiStore store, {
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(const Size(360, 800));
  await tester.pumpWidget(
    MaterialApp(
      theme: routineTheme(),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Form(
            child: StatefulBuilder(
              builder: (c, set) => WorkoutExerciseCard(
                entry: e,
                store: store,
                changed: () => set(() {}),
                remove: () {},
                complete: (i) => set(
                  () => e['sets'][i]['complete'] =
                      e['sets'][i]['complete'] != true,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RoutineStore.channel, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RoutineStore.channel, null);
  });
  testWidgets(
    'Compact logging hides secondary inputs and keeps primary editing',
    (tester) async {
      final e = exercise();
      await card(tester, e, UiStore());
      expect(find.byType(TextFormField), findsNWidgets(6));
      expect(find.text('RPE (optional)'), findsNothing);
      expect(find.text('Superset: none'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, '62.5');
      await tester.pump();
      expect(e['sets'][0]['weight'], 62.5);
      await tester.tap(find.byTooltip('Complete set 1'));
      await tester.pump();
      expect(e['sets'][0]['complete'], true);
      expect(find.byTooltip('Uncheck set 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
    },
  );
  testWidgets('Set details save type and RPE without a second row of inputs', (
    tester,
  ) async {
    final e = exercise();
    await card(tester, e, UiStore());
    await tester.tap(find.byKey(const ValueKey('set-details-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warm-up'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'RPE (optional)'),
      '8.5',
    );
    await tester.ensureVisible(find.text('Save set details'));
    await tester.tap(find.text('Save set details'));
    await tester.pumpAndSettle();
    expect(e['sets'][0]['type'], 'Warm-up');
    expect(e['sets'][0]['rpe'], 8.5);
    expect(find.text('Warm-up · RPE 8.5'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets('Assisted and cardio modes remain compact at large text sizes', (
    tester,
  ) async {
    for (final mode in ['Assisted', 'Cardio', 'Timed']) {
      final e = exercise(mode: mode);
      await card(tester, e, UiStore(), scale: 1.5);
      expect(tester.takeException(), isNull);
      expect(
        find.byType(TextFormField),
        findsNWidgets(
          mode == 'Timed'
              ? 0
              : mode == 'Cardio'
              ? 3
              : 6,
        ),
      );
      await tester.pumpWidget(const SizedBox());
    }
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets('Rest timer remains visible after scrolling past exercises', (
    tester,
  ) async {
    final store = UiStore();
    store.data['draft'] = {
      'name': 'Push day',
      'notes': '',
      'date': DateTime.now().millisecondsSinceEpoch,
      'pausedMillis': 0,
      'pausedAt': 0,
      'rest': DateTime.now()
          .add(const Duration(minutes: 2))
          .millisecondsSinceEpoch,
      'entries': [
        exercise(),
        exercise()
          ..['id'] = 2
          ..['name'] = 'Incline Dumbbell Bench Press',
      ],
    };
    await tester.binding.setSurfaceSize(const Size(360, 800));
    await tester.pumpWidget(
      MaterialApp(
        theme: routineTheme(),
        home: WorkoutScreen(store: store),
      ),
    );
    await tester.pump();
    expect(find.text('Skip'), findsOneWidget);
    final original = tester.getCenter(find.text('+30s'));
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump();
    expect(tester.getCenter(find.text('+30s')), original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.binding.setSurfaceSize(null);
  });
}
