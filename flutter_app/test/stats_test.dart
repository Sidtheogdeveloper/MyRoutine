import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/models.dart';

void main() {
  Json workout(
    DateTime date, {
    double weight = 60,
    int reps = 10,
    int count = 1,
  }) => {
    'date': date.millisecondsSinceEpoch,
    'entries': [
      {
        'id': 1,
        'muscle': 'Chest',
        'sets': List.generate(
          count,
          (_) => {...newSet(weight: weight, reps: reps), 'complete': true},
        ),
      },
    ],
  };
  test('Empty history gives no invented XP or progress', () {
    final stats = TrainingStats([]);
    expect(stats.xp, 0);
    expect(stats.level, 1);
    expect(stats.streak, 0);
    expect(stats.totalVolume, 0);
  });
  test('Weekly totals exclude previous and future sessions', () {
    final stats = TrainingStats([
      workout(DateTime(2026, 10, 11)),
      workout(DateTime(2026, 10, 12)),
      workout(DateTime(2026, 10, 15)),
    ], now: DateTime(2026, 10, 12, 12));
    expect(stats.week.length, 1);
    expect(stats.weeklyVolume, 600);
    expect(stats.weeklySets, 1);
    expect(stats.records[1], 60);
  });
  test('Recovery days and prior week do not break a streak', () {
    final stats = TrainingStats([
      workout(DateTime(2026, 10, 5)),
      workout(DateTime(2026, 9, 28)),
    ], now: DateTime(2026, 10, 12));
    expect(stats.streak, 2);
  });
  test('XP caps and one-rep maximum rules match native app', () {
    expect(sessionXp(0), 0);
    expect(sessionXp(100), 500);
    expect(e1rm(100, 1), 100);
    expect(e1rm(60, 10), 80);
    expect(e1rm(100, 20), 0);
    expect(e1rm(0, 10), 0);
  });
  test('Working muscle counts can exclude warm-up sets', () {
    final w = workout(DateTime(2026, 10, 12), count: 2);
    (w['entries'][0]['sets'][0] as Json)['type'] = 'Warm-up';
    final stats = TrainingStats([w], now: DateTime(2026, 10, 12, 12));
    expect(stats.muscles()['Chest'], 2);
    expect(stats.muscles(workingOnly: true)['Chest'], 1);
  });
  test('Draft deep copy does not mutate source sets', () {
    final original = workout(DateTime(2026, 10, 12));
    final copy = copyJson(original);
    copy['entries'][0]['sets'][0]['weight'] = 90;
    expect(original['entries'][0]['sets'][0]['weight'], 60);
  });
}
