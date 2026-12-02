import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'models.dart';
import 'cardio_data.dart';
import 'store.dart';
import 'theme.dart';
import 'training_features.dart';
import 'online_workout_ai.dart';

List<Json> aiChoices(Iterable<Json> entries) {
  final choices = <int, Json>{};
  for (final entry in entries) {
    final name = '${entry['name']}';
    choices.putIfAbsent(
      integer(entry['id']),
      () => {
        'id': integer(entry['id']),
        'name': name.substring(0, min(100, name.length)),
        'mode': loggingMode(entry),
        'pattern': entry['pattern'],
        'muscle': entry['muscle'],
        if (entry['equipment'] case final String equipment)
          'equipment': equipment,
      },
    );
  }
  return choices.values.toList();
}

const coachWeekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

Json weeklyAiData(RoutineStore store, DateTime now) {
  final monday = weekStart(now);
  DateTime day(int offset) =>
      DateTime(monday.year, monday.month, monday.day + offset);
  final priorCutoff = DateTime(
    now.year,
    now.month,
    now.day - 7,
    now.hour,
    now.minute,
  );
  final current = <Json>[];
  final previous = <Json>[];
  final trainingDates = List.generate(7, (_) => <String>{});
  for (final workout in store.workouts) {
    if (workout['cardio'] is! Map && setCount(workout) == 0) continue;
    final date = DateTime.fromMillisecondsSinceEpoch(integer(workout['date']));
    if (date.isAfter(now) || date.isBefore(day(-56))) continue;
    if (!date.isBefore(monday)) {
      current.add(workout);
    } else {
      trainingDates[date.weekday - 1].add(dateKey(date));
      if (!date.isBefore(day(-7)) && !date.isAfter(priorCutoff)) {
        previous.add(workout);
      }
    }
  }

  double? fiveKmPace(List<Json> workouts) {
    var millis = 0;
    var meters = 0.0;
    for (final w in workouts) {
      final track = w['cardio'];
      if (track is! Map || track['activity'] != 'Running') continue;
      final distance = number(track['distanceMeters']);
      final moving = integer(track['elapsedMillis']);
      if (distance < 4750 || distance > 5250 || moving <= 0) continue;
      meters += distance;
      millis += moving;
    }
    return meters == 0 ? null : millis / meters;
  }

  final plans = {for (var i = 1; i <= 7; i++) i: store.routine(i)};
  final openDays =
      [
        for (var i = 1; i <= 7; i++)
          if ((plans[i] == null || plans[i]?['rest'] == true) &&
              trainingDates[i - 1].isNotEmpty)
            i,
      ]..sort((a, b) {
        final frequency = trainingDates[b - 1].length.compareTo(
          trainingDates[a - 1].length,
        );
        if (frequency != 0) return frequency;
        return ((a - now.weekday + 7) % 7).compareTo((b - now.weekday + 7) % 7);
      });

  Json? missed;
  for (var i = 1; i < now.weekday; i++) {
    final plan = plans[i];
    if (plan == null || plan['rest'] == true) continue;
    final ids = rows(plan['entries']).map((e) => e['id']).toSet();
    if (ids.isEmpty) continue;
    final name = (plan['name'] as String? ?? '').trim();
    final completed = current.any((w) {
      if (w['cardio'] is Map) return false;
      final logged = rows(w['entries']).map((e) => e['id']).toSet();
      return (name.isNotEmpty &&
              (w['name'] as String? ?? '').trim().toLowerCase() ==
                  name.toLowerCase()) ||
          logged.intersection(ids).length * 2 >= ids.length;
    });
    if (completed) continue;
    final target = openDays.firstOrNull;
    missed = {
      'name': name.isEmpty ? 'Your ${coachWeekdays[i - 1]} routine' : name,
      'fromDay': i,
      'toDay': ?target,
      'source': copyJson(plan),
      if (target != null && plans[target] != null)
        'destination': copyJson(plans[target]!),
    };
    break;
  }

  return {
    'thisWeek': true,
    'current': {
      'sessions': current.length,
      'days': current
          .map(
            (w) => dateKey(
              DateTime.fromMillisecondsSinceEpoch(integer(w['date'])),
            ),
          )
          .toSet()
          .length,
      'fiveKmPace': fiveKmPace(current),
    },
    'previous': {
      'sessions': previous.length,
      'fiveKmPace': fiveKmPace(previous),
    },
    'missed': missed,
  };
}

Json cardioAiData(RoutineStore store, Json workout) {
  final cardio = Map<String, dynamic>.from(workout['cardio'] as Map);
  final distance = number(cardio['distanceMeters']);
  final similar = store.workouts
      .where((w) {
        final track = w['cardio'];
        return track is Map &&
            w['id'] != workout['id'] &&
            integer(w['date']) < integer(workout['date']) &&
            track['activity'] == cardio['activity'] &&
            number(track['elapsedMillis']) > 0 &&
            number(track['distanceMeters']) > 0 &&
            (number(track['distanceMeters']) - distance).abs() <= distance * .2;
      })
      .take(5);
  return {
    'activity': cardio['activity'],
    'meters': distance,
    'activeMillis': integer(cardio['elapsedMillis']),
    'autoPausedMillis': cardio['autoPausedMillis'],
    'splits': kilometreSplits(cardio),
    'comparisons': [
      for (final w in similar)
        {
          'meters': w['cardio']['distanceMeters'],
          'activeMillis': w['cardio']['elapsedMillis'],
        },
    ],
  };
}

class AiAction extends StatefulWidget {
  const AiAction({
    super.key,
    required this.title,
    required this.answer,
    required this.result,
    this.typed = false,
    this.voice = false,
    this.extra,
    this.queryLabel,
    this.queryHint,
    this.optionalQuery = false,
    this.initialQuery = '',
    this.showPromptBubble = false,
  });
  final String title;
  final Widget Function(Json value) result;
  final bool typed, voice;
  final Widget? extra;
  final String? queryLabel, queryHint;
  final bool optionalQuery;
  final String initialQuery;
  final bool showPromptBubble;
  final FutureOr<Json> Function(String) answer;
  @override
  State<AiAction> createState() => _AiActionState();
}

class _AiActionState extends State<AiAction> {
  late final text = TextEditingController(text: widget.initialQuery);
  bool listening = false;
  bool answering = false;
  Json? result;
  String? problem;
  String? submittedPrompt;

  Future<void> generate() async {
    if (answering) return;
    try {
      final query = text.text.trim();
      if (widget.typed && !widget.optionalQuery && query.isEmpty) {
        throw const FormatException('Enter something first.');
      }
      if (widget.typed) FocusScope.of(context).unfocus();
      final response = widget.answer(query);
      if (response is Future<Json>) {
        setState(() {
          answering = true;
          result = null;
          problem = null;
          submittedPrompt = widget.showPromptBubble ? query : null;
        });
      }
      final value = await response;
      if (!mounted) return;
      setState(() {
        result = value;
        problem = null;
        submittedPrompt = widget.showPromptBubble ? query : null;
      });
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        result = null;
        problem = e.message;
      });
    } finally {
      if (mounted && answering) setState(() => answering = false);
    }
  }

  Future<void> dictate() async {
    setState(() {
      listening = true;
      problem = null;
    });
    try {
      final words = await RoutineStore.channel.invokeMethod<String>(
        'transcribeSet',
      );
      if (mounted && words != null) text.text = words;
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              problem = 'On-device speech is unavailable. Type your set below.',
        );
      }
    } finally {
      if (mounted) setState(() => listening = false);
    }
  }

  Future<void> _cancelSpeech() async {
    try {
      await RoutineStore.channel.invokeMethod<void>('cancelTranscription');
    } catch (_) {}
  }

  @override
  void dispose() {
    if (listening) _cancelSpeech();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.extra != null) widget.extra!,
      if (WorkoutAiScope.maybeCloud(context) case final cloud?)
        ListenableBuilder(
          listenable: cloud,
          builder: (context, _) => cloud.online && cloud.verified
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Online AI shares your request and relevant workout details with NVIDIA.',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: context.subtle),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      if (widget.typed) ...[
        TextField(
          controller: text,
          maxLength: 500,
          enabled: !listening && !answering,
          onSubmitted: (_) => generate(),
          decoration: InputDecoration(
            labelText: widget.queryLabel,
            hintText: widget.queryHint,
          ),
        ),
      ],
      if (widget.voice)
        TextButton.icon(
          onPressed: listening ? _cancelSpeech : dictate,
          icon: Icon(listening ? Icons.stop : Icons.mic_none),
          label: Text(listening ? 'Cancel recording' : 'Dictate set'),
        ),
      FilledButton.tonal(
        onPressed: listening || answering ? null : generate,
        child: Text(answering ? 'Working on it…' : widget.title),
      ),
      if (answering) const LinearProgressIndicator(),
      if (submittedPrompt case final String prompt when prompt.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 8, left: 28),
          child: Align(
            alignment: Alignment.centerRight,
            child: GlassSurface(
              highlighted: true,
              padding: const EdgeInsets.all(12),
              child: Text(prompt),
            ),
          ),
        ),
      if (problem != null) Text(problem!),
      if (result?['aiNote'] case final String note) Text(note),
      if (result case final value?)
        if (value['clarify'] case final String clarification)
          Text(clarification)
        else if (widget.showPromptBubble)
          GlassSurface(child: widget.result(value))
        else
          widget.result(value),
    ],
  );
}

Widget aiNarrative(Json result) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final key in ['finding', 'timing', 'splitsNote', 'suggestion'])
      if (result[key] case final String paragraph)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(paragraph)),
    if (result['aiFinding'] != null || result['aiSuggestion'] != null) ...[
      const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Text(
          'Nemotron’s take',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      for (final key in ['aiFinding', 'aiSuggestion'])
        if (result[key] case final String paragraph)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(paragraph),
          ),
    ],
  ],
);

Widget weeklyCoachResult(
  BuildContext context,
  RoutineStore store,
  Json result,
) {
  final move = result['move'] as Json?;
  final from = integer(move?['fromDay']);
  final to = integer(move?['toDay']);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      aiNarrative(result),
      if (move != null)
        TextButton(
          onPressed: () async {
            final name = move['name'];
            final fromName = coachWeekdays[from - 1];
            final toName = coachWeekdays[to - 1];
            if (!await confirm(
                  context,
                  'Move $name to $toName?',
                  'This moves the recurring routine from $fromName to $toName.',
                  action: 'Move routine',
                ) ||
                !context.mounted) {
              return;
            }
            try {
              await store.moveRoutine(
                from,
                to,
                move['source'] as Json,
                move['destination'] as Json?,
              );
              if (context.mounted) message(context, 'Moved $name to $toName.');
            } catch (error) {
              if (context.mounted) {
                message(
                  context,
                  'Could not move the routine. Generate a new coach review and try again.',
                );
              }
            }
          },
          child: Text('Review move to ${coachWeekdays[to - 1]}'),
        ),
    ],
  );
}

({String answer, List<Json> matches}) queryWorkoutHistory(
  RoutineStore store,
  Json query,
) {
  if (query['metric'] == 'weeklyTrainingDays') {
    final monday = weekStart(DateTime.now());
    DateTime previous(int days) =>
        DateTime(monday.year, monday.month, monday.day - days);
    final lastStart = previous(7).millisecondsSinceEpoch;
    final priorStart = previous(14).millisecondsSinceEpoch;
    final end = monday.millisecondsSinceEpoch;
    final last = <String>{}, prior = <String>{};
    final workouts = <Json>[];
    for (final workout in store.workouts) {
      final timestamp = integer(workout['date']);
      if (timestamp < priorStart ||
          timestamp >= end ||
          (setCount(workout) == 0 && workout['cardio'] is! Map)) {
        continue;
      }
      final day = dateKey(DateTime.fromMillisecondsSinceEpoch(timestamp));
      (timestamp >= lastStart ? last : prior).add(day);
      workouts.add(workout);
    }
    String days(int count) => '$count training ${count == 1 ? 'day' : 'days'}';
    return (
      answer:
          '${days(last.length)} last week and ${days(prior.length)} the week before.',
      matches: workouts,
    );
  }
  final requested = query['exerciseId'];
  int? parseDate(Object? value) {
    if (value == null) return null;
    final parsed = DateTime.tryParse('$value');
    if (parsed == null || dateKey(parsed) != value) {
      throw const FormatException('The date was unclear.');
    }
    return parsed.millisecondsSinceEpoch;
  }

  final from = parseDate(query['start']), until = parseDate(query['end']);
  if (from != null && until != null && from > until) {
    throw const FormatException('The date range was unclear.');
  }
  final matches = <Json>[];
  final trainingDays = <String>{};
  final metric = query['metric'];
  var best = 0.0, distance = 0.0, total = 0.0;
  for (final w in store.workouts) {
    final d = DateTime.fromMillisecondsSinceEpoch(integer(w['date']));
    final day = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
    if ((from != null && day < from) || (until != null && day > until)) {
      continue;
    }
    if (w['cardio'] case final Map cardio when requested == null) {
      if (query['activity'] != null &&
          cardio['activity'] != query['activity']) {
        continue;
      }
      if (metric == 'totalDistance' || metric == 'averagePace') {
        final meters = number(cardio['distanceMeters']);
        final millis = number(cardio['elapsedMillis']);
        if (metric == 'averagePace' && (meters <= 0 || millis <= 0)) continue;
        distance += meters / 1000;
        total += millis;
        matches.add(w);
        continue;
      }
      if (metric == 'totalTime') {
        total += number(cardio['elapsedMillis']) / 1000;
        matches.add(w);
        continue;
      }
      if (metric == 'sessions' || metric == 'trainingDays') {
        trainingDays.add(dateKey(d));
        matches.add(w);
        continue;
      }
    }
    if (query['activity'] != null) continue;
    var matched = false;
    for (final entry in rows(w['entries'])) {
      if (requested != null && integer(entry['id']) != requested) continue;
      final mode = loggingMode(entry);
      for (final set in rows(entry['sets'])) {
        if (set['complete'] == false || set['type'] == 'Warm-up') continue;
        final weight = number(set['weight']),
            reps = integer(set['reps']),
            seconds = number(set['seconds']);
        if (query['minWeightKg'] != null &&
            (mode != 'Strength' || weight < number(query['minWeightKg']))) {
          continue;
        }
        if (query['minReps'] != null && reps < integer(query['minReps'])) {
          continue;
        }
        final value = switch (metric) {
          'maxWeight' => mode == 'Strength' ? weight : null,
          'maxReps' =>
            ['Strength', 'Bodyweight', 'Assisted'].contains(mode)
                ? reps.toDouble()
                : null,
          'maxHold' => mode == 'Timed' && seconds > 0 ? seconds : null,
          'totalDistance' => mode == 'Cardio' ? number(set['distance']) : null,
          'averagePace' => null,
          'totalVolume' => switch (mode) {
            'Strength' || 'Bodyweight' || 'Assisted' => setVolume(entry, set),
            _ => null,
          },
          'totalSets' => 1.0,
          'totalTime' =>
            requested == null
                ? 0.0
                : seconds > 0
                ? seconds
                : null,
          _ => 0.0,
        };
        if (value == null) continue;
        matched = true;
        best = max(best, value);
        if (metric == 'totalDistance') distance += value;
        if (metric == 'totalVolume' ||
            metric == 'totalSets' ||
            metric == 'totalTime') {
          total += value;
        }
      }
    }
    if (matched) {
      if (metric == 'totalTime' && requested == null) {
        total += number(w['duration']);
      }
      matches.add(w);
      trainingDays.add(dateKey(d));
    }
  }
  final answer = matches.isEmpty
      ? 'No matching workouts.'
      : switch (metric) {
          'maxWeight' => 'Heaviest set: ${store.weight(best)}',
          'maxReps' => 'Most reps in a set: ${best.toInt()}',
          'maxHold' => 'Longest hold: ${best.toInt()} seconds',
          'totalDistance' =>
            'Total distance: ${distance.toStringAsFixed(2)} km',
          'averagePace' =>
            query['activity'] == 'Cycling'
                ? 'Average cycling speed: ${(distance * 3600000 / total).toStringAsFixed(1)} km/h'
                : 'Average ${(query['activity'] as String).toLowerCase()} pace: ${cardioPace(distance * 1000, total.round())}/km',
          'totalVolume' => 'Recorded lifting volume: ${store.weight(total)}',
          'totalSets' =>
            '${total.toInt()} completed ${total == 1 ? 'set' : 'sets'} excluding warm-ups',
          'totalTime' => 'Recorded time: ${durationLabel(total.round())}',
          'trainingDays' =>
            '${trainingDays.length} training ${trainingDays.length == 1 ? 'day' : 'days'}',
          _ =>
            '${matches.length} matching ${matches.length == 1 ? 'workout' : 'workouts'}',
        };
  return (answer: answer, matches: matches);
}
