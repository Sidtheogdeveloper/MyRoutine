import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/main.dart';
import 'package:myroutine/store.dart';

class MemoryStore extends RoutineStore {
  @override
  Future<void> save() async {
    notifyListeners();
  }
}

void main() {
  testWidgets('First launch shows onboarding', (tester) async {
    await tester.pumpWidget(RoutineApp(store: MemoryStore()));
    expect(find.text('Create your athlete profile'), findsOneWidget);
  });
  testWidgets('Profile opens six tabs with empty real data', (tester) async {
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
      'Cardio',
      'Progress',
      'Quests',
      'You',
    ]) {
      expect(find.text(tab), findsOneWidget);
    }
    await tester.tap(find.text('Train'));
    await tester.pumpAndSettle();
    expect(find.text('Train with intent.'), findsOneWidget);
    await tester.tap(find.text('Cardio'));
    await tester.pumpAndSettle();
    expect(find.text('Go a little further.'), findsOneWidget);
    await tester.tap(find.text('Progress'));
    await tester.pumpAndSettle();
    expect(find.text('Your work adds up.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Quests'));
    await tester.pumpAndSettle();
    expect(find.text('Rookie'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();
    expect(find.text('Physical profile'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
