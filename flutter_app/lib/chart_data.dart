import 'dart:math';

import 'models.dart';

class ChartSample {
  final DateTime date;
  final double value;
  const ChartSample(this.date, this.value);
}

List<ChartSample> trendSamples({
  required List<Json> workouts,
  List<Json> bodyweights = const [],
  required String metric,
  int? exerciseId,
  required DateTime now,
  int days = 30,
}) {
  final start = DateTime(now.year, now.month, now.day - days + 1),
      today = DateTime(now.year, now.month, now.day);
  final values = <String, ChartSample>{};
  if (metric == 'bodyweight') {
    final checks = [...bodyweights]
      ..sort((a, b) => integer(a['date']).compareTo(integer(b['date'])));
    for (final check in checks) {
      if (integer(check['date']) > now.millisecondsSinceEpoch) continue;
      final date = DateTime.fromMillisecondsSinceEpoch(integer(check['date']));
      final day = DateTime(date.year, date.month, date.day);
      if (day.isBefore(start) ||
          day.isAfter(today) ||
          number(check['kg']) <= 0) {
        continue;
      }
      values[dateKey(day)] = ChartSample(day, number(check['kg']));
    }
  } else {
    for (final w in workouts) {
      if (integer(w['date']) > now.millisecondsSinceEpoch) continue;
      final date = DateTime.fromMillisecondsSinceEpoch(integer(w['date'])),
          day = DateTime(date.year, date.month, date.day);
      if (day.isBefore(start) || day.isAfter(today) || setCount(w) == 0) {
        continue;
      }
      final key = dateKey(day), old = values[key]?.value ?? 0;
      if (metric == 'volume') {
        values[key] = ChartSample(day, old + volume(w));
        continue;
      }
      if (metric == 'consistency') {
        values[key] = ChartSample(day, old + 1);
        continue;
      }
      for (final e in rows(w['entries']).where((e) => e['id'] == exerciseId)) {
        for (final s in rows(e['sets']).where((s) => s['type'] != 'Warm-up')) {
          final v = switch (metric) {
            'strength' =>
              loggingMode(e) == 'Strength'
                  ? e1rm(number(s['weight']), integer(s['reps']))
                  : 0.0,
            'reps' => integer(s['reps']).toDouble(),
            'seconds' => number(s['seconds']),
            'distance' => number(s['distance']),
            'assistance' => number(s['assistance']),
            _ => 0.0,
          };
          if (v <= 0 && metric != 'assistance') continue;
          final existing = values[key];
          values[key] = ChartSample(
            day,
            metric == 'assistance'
                ? existing == null
                      ? v
                      : min(existing.value, v)
                : max(existing?.value ?? 0, v),
          );
        }
      }
    }
  }
  if (metric == 'volume' || metric == 'consistency') {
    final full = <ChartSample>[];
    for (var i = 0; i < days; i++) {
      final day = DateTime(start.year, start.month, start.day + i);
      full.add(values[dateKey(day)] ?? ChartSample(day, 0));
    }
    if (metric == 'consistency' && days >= 90) {
      final weekly = <String, ChartSample>{};
      for (final s in full) {
        final week = weekStart(s.date), key = dateKey(week);
        weekly[key] = ChartSample(week, (weekly[key]?.value ?? 0) + s.value);
      }
      return weekly.values.toList();
    }
    return full;
  }
  return values.values.toList()..sort((a, b) => a.date.compareTo(b.date));
}
