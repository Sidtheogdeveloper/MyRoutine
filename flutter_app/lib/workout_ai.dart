import 'dart:math';

import 'cardio_data.dart';
import 'models.dart';

Json workoutAdvice(String operation, Json input) => switch (operation) {
  'weekly' => _weekly(input),
  'cardio' => _cardio(input),
  'routine' => _routine(input),
  'set' => _set(input),
  'history' => _history(input),
  _ => throw const FormatException('Unknown workout tool.'),
};

String? coachIntent(String request) {
  final text = _clean(request);
  final asksForPlan =
      RegExp(r'\b(routine|training plan|workout plan|program|programme)\b')
          .hasMatch(text) &&
      RegExp(
        r'\b(give|make|create|design|write|build|suggest|generate|recommend|put together)\b',
      ).hasMatch(text);
  final refersToExisting = RegExp(
    r'\b(adapt|shorten|replace|substitute|existing|current routine)\b',
  ).hasMatch(text);
  if (asksForPlan && !refersToExisting) return 'createRoutine';
  if (text.contains('weekly coach') ||
      text.contains('review this week') ||
      text.contains('how did i do this week') ||
      text.contains('missed leg day')) {
    return 'weekly';
  }
  if (RegExp(r'\b(recap|analyse|analyze|summarize|review)\b').hasMatch(text) &&
      RegExp(
        r'\b(run|running|jog|jogging|ride|cycling|walk|walking|hike|hiking|cardio)\b',
      ).hasMatch(text)) {
    return 'cardio';
  }
  if (RegExp(r'\b(adapt|shorten|substitute|replace)\b').hasMatch(text) ||
      (RegExp(r'\b(minute|minutes|mins|hour|hours)\b').hasMatch(text) &&
          RegExp(r'\b(only|equipment|dumbbells|bodyweight)\b')
              .hasMatch(text))) {
    return 'routine';
  }
  return null;
}

bool coachKnowledgeQuestion(String request) {
  final text = _clean(request);
  return RegExp(
        r'^(what does .+ mean|what is (?:a |an |the meaning of )|define |explain |what s the difference|what is the difference|how (?:should|can|do) i )',
      ).hasMatch(text) &&
      !RegExp(r'\b(my|last|today|logged|recorded|yesterday|this week)\b')
          .hasMatch(text);
}

Json _clarify(String message) => {'clarify': message};
String _clean(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

List<Json> _matches(String text, List<Json> choices) {
  final query = ' ${_clean(text)} ';
  String name(Json choice) => ' ${_clean(choice['name'] as String)} ';
  final exact = choices
      .where((e) => name(e).trim().isNotEmpty && query.contains(name(e)))
      .toList();
  if (exact.isNotEmpty) {
    return exact
        .where(
          (e) => !exact.any((other) {
            return name(other) != name(e) &&
                name(other).contains(name(e)) &&
                !query.replaceAll(name(other), ' ').contains(name(e));
          }),
        )
        .toList();
  }
  final words = query
      .split(' ')
      .where((s) => s.length > 2 && !_queryWords.contains(s));
  return choices
      .where((e) => words.any((s) => name(e).contains(' $s ')))
      .toList();
}

const _queryWords = {
  'workout',
  'workouts',
  'session',
  'sessions',
  'list',
  'show',
  'last',
  'week',
  'weeks',
  'days',
  'this',
  'month',
  'year',
  'today',
  'yesterday',
  'training',
  'when',
  'what',
  'which',
  'how',
  'many',
  'much',
  'did',
  'for',
  'the',
  'and',
  'ago',
  'most',
  'best',
  'heaviest',
  'weight',
  'reps',
  'rep',
  'hold',
  'longest',
  'distance',
  'volume',
  'lifting',
  'pace',
  'average',
  'sets',
  'duration',
  'time',
  'cardio',
  'maximum',
  'max',
  'seconds',
  'minutes',
  'count',
  'compare',
  'compared',
  'before',
  'total',
  'logged',
};

Json _history(Json input) {
  final text = (input['text'] as String).toLowerCase().trim();
  final today = DateTime.tryParse(input['today'] as String);
  if (today == null) {
    throw const FormatException('Could not read today’s date.');
  }
  bool has(String pattern) => RegExp(pattern).hasMatch(text);
  final activity = switch (true) {
    _ when has(r'\b(?:run|running|runs|jog|jogging|jogs)\b') => 'Running',
    _ when has(r'\b(?:walk|walking|walks)\b') => 'Walking',
    _ when has(r'\b(?:bike|biking|cycling|rides?)\b') => 'Cycling',
    _ when has(r'\b(?:hike|hiking|hikes)\b') => 'Hiking',
    _ => null,
  };
  final choices = _matches(text, rows(input['choices']));
  if (choices.length > 1) return _clarify('Which exercise? Try its full name.');
  final exercise = choices.singleOrNull;
  final days = has(r'\btraining days\b|\bdays did i (?:train|work out)\b');
  if (has(r'\bcompare|\bversus\b|\bvs\b|\bweek before\b')) {
    if (days &&
        exercise == null &&
        has(r'\blast week\b') &&
        has(r'\bweek before\b|\bprevious week\b|\bcompared to before\b')) {
      return {'exerciseId': null, 'metric': 'weeklyTrainingDays'};
    }
    return _clarify(
      'Try “Compare training days last week with the week before”.',
    );
  }
  final metric = switch (true) {
    _ when days => 'trainingDays',
    _ when has(r'\bheaviest\b|\bmax(?:imum)? weight\b|\bweight record\b') =>
      'maxWeight',
    _ when has(r'\b(?:most|max(?:imum)?|best) reps\b|\brep record\b') =>
      'maxReps',
    _ when has(r'\blongest\b.*\b(?:hold|plank)\b|\bmax hold\b') => 'maxHold',
    _
        when has(
          r'\b(?:average|overall) (?:(?:running|walking|cycling|hiking) )?(?:pace|speed)\b',
        ) =>
      'averagePace',
    _ when has(r'\b(?:lifting|total|training) volume\b') => 'totalVolume',
    _ when has(r'\b(?:total|completed|how many) sets\b') => 'totalSets',
    _
        when has(
          r'\b(?:total|training|moving|recording) time\b|\btotal duration\b',
        ) =>
      'totalTime',
    _
        when has(
          r'\bdistance\b|\bkilomet(?:er|re)s\b|\bhow far\b|\btotal km\b',
        ) =>
      'totalDistance',
    _
        when activity != null ||
            has(r'\bworkouts?\b|\bsessions?\b|\bwhen did i\b|\btrained\b') =>
      'sessions',
    _ => null,
  };
  if (metric == null ||
      has(r'\b(?:at least|at most|more than|less than|over|under)\s+\d')) {
    return _clarify(
      'Try “List sessions last week”, “Heaviest bench press”, “Longest plank”, or “Total cardio distance”.',
    );
  }
  if (exercise == null &&
      has(
        r'\b(?:for|of)\s+(?!(?:the|last|this|all|cardio|workouts?|sessions?|training|time)\b)[a-z]',
      )) {
    return _clarify(
      'I couldn’t match that exercise in your saved workouts. Try its full name.',
    );
  }
  final monday = weekStart(today);
  DateTime shift(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);
  DateTime? start, end;
  final dates = RegExp(r'\b\d{4}-\d{2}-\d{2}\b')
      .allMatches(text)
      .map((m) => m[0]!)
      .toList();
  final lastDays = RegExp(r'\b(?:last|past) (\d{1,3}) days\b').firstMatch(text);
  if (dates.isNotEmpty) {
    start = DateTime.tryParse(dates.first);
    end = DateTime.tryParse(dates.last);
    if (dates.length > 2 ||
        start == null ||
        end == null ||
        start.isAfter(end) ||
        dateKey(start) != dates.first ||
        dateKey(end) != dates.last ||
        has(r'\b(?:before|after|since|until)\b')) {
      return _clarify('Enter one date or a date range in YYYY-MM-DD format.');
    }
  } else if (lastDays != null) {
    final count = int.parse(lastDays[1]!);
    if (count == 0) return _clarify('Enter at least one day.');
    (start, end) = (shift(today, 1 - count), today);
  } else if (has(r'\blast week\b')) {
    (start, end) = (shift(monday, -7), shift(monday, -1));
  } else if (has(r'\bthis week\b')) {
    (start, end) = (monday, today);
  } else if (has(r'\blast month\b')) {
    (start, end) = (
      DateTime(today.year, today.month - 1),
      DateTime(today.year, today.month, 0),
    );
  } else if (has(r'\bthis month\b')) {
    (start, end) = (DateTime(today.year, today.month), today);
  } else if (has(r'\bthis year\b')) {
    (start, end) = (DateTime(today.year), today);
  } else if (has(r'\byesterday\b')) {
    start = end = shift(today, -1);
  } else if (has(r'\btoday\b')) {
    start = end = today;
  } else if (has(
    r'\b(?:between|since|before|after|from|until|ago|last year)\b',
  )) {
    return _clarify('Try “last week” or a date in YYYY-MM-DD format.');
  }
  if (exercise == null &&
      (metric == 'maxWeight' || metric == 'maxReps' || metric == 'maxHold') &&
      !has(r'\b(?:overall|any exercise|all exercises)\b')) {
    return _clarify(
      'Name an exercise from your workout history, or add “overall”.',
    );
  }
  return {
    'metric': metric,
    'exerciseId': exercise?['id'],
    if (metric == 'averagePace' && exercise == null)
      'activity': activity ?? 'Running',
    if (exercise == null &&
        (metric == 'sessions' ||
            metric == 'totalDistance' ||
            metric == 'totalTime' ||
            metric == 'trainingDays'))
      'activity': activity,
    'start': start == null ? null : dateKey(start),
    'end': end == null ? null : dateKey(end),
  };
}

Json _set(Json input) {
  final description = (input['text'] as String).toLowerCase();
  final matches = _matches(description, rows(input['choices']));
  if (matches.length != 1) {
    return _clarify('Name one exercise from this workout.');
  }
  final text = _spokenNumbers(description.replaceAll(',', '.'));
  final choice = matches.single;
  final mode = choice['mode'];
  final loads = RegExp(
    r'\b(\d+(?:\.\d+)?)\s*(kg|kilos?|kilograms?|lbs?|pounds?)\b',
  ).allMatches(text).toList();
  final repValues = RegExp(r'\b(\d+)\s*reps?\b').allMatches(text).toList();
  if (loads.length > 1 ||
      repValues.length > 1 ||
      RegExp(
        r'\b(?:[2-9]|\d{2,})\s*sets\b|\bminus\s+\d|(?<![a-z])\-\d|\b\d+\.\d+\s*reps?\b',
      ).hasMatch(text)) {
    return _clarify('Describe one set with positive numbers.');
  }
  final inline = RegExp(r'(?:kg|lb|lbs)\s*[x×]\s*(\d+)\b').firstMatch(text);
  final reps = double.tryParse(repValues.singleOrNull?[1] ?? inline?[1] ?? '');
  final weight = double.tryParse(loads.singleOrNull?[1] ?? '');
  final units = loads.singleOrNull?[2];
  final duration = RegExp(r'\b(\d+)\s*(minutes?|mins?|m|seconds?|secs?|s)\b')
      .allMatches(text)
      .fold<int>(
        0,
        (sum, m) =>
            sum +
            (int.tryParse(m[1]!) ?? 86401) * (m[2]!.startsWith('m') ? 60 : 1),
      );
  final km = RegExp(
    r'\b(\d+(?:\.\d+)?)\s*(km|mi|miles?|kilometres?|kilometers?)\b',
  ).firstMatch(text);
  final distance = km == null
      ? null
      : double.parse(km[1]!) * (km[2]!.startsWith('mi') ? 1.609344 : 1);
  final rpe = double.tryParse(
    RegExp(r'\brpe\s*(\d+(?:\.\d+)?)\b').firstMatch(text)?[1] ?? '',
  );
  if ((reps != null && (reps < 1 || reps > 1000)) ||
      (weight != null && weight > 5000) ||
      duration > 86400 ||
      (distance != null && distance > 1000) ||
      (rpe != null && rpe > 10)) {
    return _clarify(
      'One of the set values is out of range. Check the numbers and units.',
    );
  }
  final byTime = mode == 'Timed' || mode == 'Cardio';
  if (byTime && duration == 0) {
    return _clarify('Include a duration, such as “1 minute 20 seconds”.');
  }
  if (!byTime && reps == null) {
    return _clarify('Include the rep count, such as “8 reps”.');
  }
  if ((mode == 'Strength' || mode == 'Assisted') && weight == null) {
    return _clarify('Include a weight and unit, such as “60 kg”.');
  }
  return {
    'exerciseId': choice['id'],
    'reps': reps?.toInt(),
    'load': mode == 'Strength' ? weight : null,
    'assistance': mode == 'Assisted' ? weight : null,
    'unit': units == null
        ? null
        : units.startsWith('k')
        ? 'kg'
        : 'lb',
    'seconds': duration > 0 ? duration : null,
    'distanceKm': distance,
    'rpe': rpe,
  };
}

String _spokenNumbers(String text) {
  const small = [
    'zero',
    'one',
    'two',
    'three',
    'four',
    'five',
    'six',
    'seven',
    'eight',
    'nine',
    'ten',
    'eleven',
    'twelve',
    'thirteen',
    'fourteen',
    'fifteen',
    'sixteen',
    'seventeen',
    'eighteen',
    'nineteen',
  ];
  const tens = [
    'twenty',
    'thirty',
    'forty',
    'fifty',
    'sixty',
    'seventy',
    'eighty',
    'ninety',
  ];
  final pattern = RegExp(
    '\\b(${tens.join('|')})(?:[ -](${small.skip(1).take(9).join('|')}))?\\b'
    '|\\b(${small.join('|')})\\b',
  );
  return text.replaceAllMapped(pattern, (m) {
    if (m[3] case final simple?) {
      return '${small.indexOf(simple)}';
    }
    final unit = m[2];
    return '${20 + tens.indexOf(m[1]!) * 10 + (unit == null ? 0 : small.indexOf(unit))}';
  });
}

Json routineConstraints(
  String request,
  List<String> equipment,
  int minutes,
  String selected,
) {
  if (request.trim().isEmpty) {
    return {'minutes': minutes, 'equipment': selected};
  }
  final text = _spokenNumbers(request.toLowerCase());
  final duration = RegExp(r'\b(\d+)\s*[- ]?\s*(minutes?|mins?|hours?|hrs?|h)\b')
      .firstMatch(text);
  if (text.contains('half an hour')) {
    minutes = 30;
  } else if (duration != null) {
    minutes = int.parse(duration[1]!);
    if (duration[2]!.startsWith('h')) minutes *= 60;
  }
  final normalized = _clean(text);
  final available = equipment.where((option) {
    final word = _clean(option);
    return ' $normalized '.contains(' $word ') ||
        ' $normalized '.contains(' ${word}s ') ||
        (word == 'bodyweight' &&
            (normalized.contains('no equipment') ||
                normalized.contains('body weight') ||
                normalized.contains('bodyweight')));
  }).toList();
  if (minutes < 5 || minutes > 180) {
    return _clarify('Choose a time between 5 and 180 minutes.');
  }
  if (available.length > 1) {
    return _clarify('Choose one equipment type for this adaptation.');
  }
  if (available.isEmpty &&
      (duration == null && !text.contains('half an hour') ||
          RegExp(r'\b(only|without|with|no)\b').hasMatch(normalized))) {
    return _clarify(
      'Tell me your time and equipment, for example “30 minutes, only dumbbells”.',
    );
  }
  if (available.isNotEmpty &&
      RegExp(r'\b(without|no)\b').hasMatch(normalized) &&
      !normalized.contains('no equipment')) {
    return _clarify('Name the equipment you can use, or choose it below.');
  }
  return {'minutes': minutes, 'equipment': available.firstOrNull ?? selected};
}

Json _routine(Json input) {
  final current = rows(input['entries']);
  if (current.isEmpty) {
    return _clarify('Add exercises to the routine before adapting it.');
  }
  final choices = rows(input['choices']);
  final minutes = integer(input['minutes'], 30);
  final items = <Json>[];
  final omitted = <String>[];
  final used = <Object?>{};
  final currentIds = current.map((e) => e['id']).toSet();
  final proposals = {
    for (final proposed in rows(input['proposal']))
      proposed['sourceIndex']: proposed,
  };
  int score(Json source, Json choice) {
    if (source['mode'] == 'Timed' || source['mode'] == 'Cardio') {
      if (source['mode'] != choice['mode']) return 0;
    } else if (choice['mode'] == 'Timed' || choice['mode'] == 'Cardio') {
      return 0;
    }
    if (source['id'] == choice['id']) return 100;
    final pattern = _clean(source['pattern'] as String? ?? '');
    final muscle = _clean(source['muscle'] as String? ?? '');
    final samePattern =
        pattern.isNotEmpty &&
        pattern == _clean(choice['pattern'] as String? ?? '');
    final sameMuscle =
        muscle.isNotEmpty &&
        muscle == _clean(choice['muscle'] as String? ?? '');
    if (pattern.isNotEmpty && !samePattern) return 0;
    return (samePattern ? 4 : 0) + (sameMuscle ? 3 : 0);
  }

  for (final source in current) {
    final ranked =
        choices
            .where(
              (e) =>
                  !used.contains(e['id']) &&
                  (!currentIds.contains(e['id']) || e['id'] == source['id']) &&
                  score(source, e) > 0,
            )
            .toList()
          ..sort((a, b) {
            final fitness = score(source, b).compareTo(score(source, a));
            return fitness == 0
                ? (a['name'] as String).compareTo(b['name'] as String)
                : fitness;
          });
    final proposed = proposals[source['index']];
    final suggested = ranked
        .where((entry) => entry['id'] == proposed?['exerciseId'])
        .firstOrNull;
    final choice = suggested ?? ranked.firstOrNull;
    if (choice == null) {
      omitted.add(
        "${source['name']} · no matching exercise with this equipment",
      );
      continue;
    }
    used.add(choice['id']);
    final rest = integer(source['restSeconds'], 90);
    items.add({
      'exerciseId': choice['id'],
      'sourceIndex': source['index'],
      'name': choice['name'],
      'original': source['name'],
      'kept': choice['id'] == source['id'],
      'reason': choice['id'] == source['id']
          ? 'Available with your equipment'
          : _clean(source['pattern'] as String? ?? '').isNotEmpty
          ? 'Same movement pattern · ${source['pattern']}'
          : 'Same primary muscle · ${source['muscle']}',
      'sets': suggested == null
          ? integer(source['sets'], 3).clamp(1, 10)
          : min(
              integer(source['sets'], 3).clamp(1, 10),
              integer(proposed?['sets'], 3).clamp(1, 10),
            ),
      'reps': suggested == null || choice['id'] == source['id']
          ? integer(source['reps'], 8).clamp(1, 1000)
          : integer(proposed?['reps'], integer(source['reps'], 8)).clamp(1, 30),
      'restSeconds': rest,
      'workSeconds': max(45, integer(source['workSeconds'])),
    });
  }

  int estimatedSeconds() =>
      180 +
      items.fold<int>(0, (total, e) {
        final sets = integer(e['sets']);
        return total +
            30 +
            sets * integer(e['workSeconds']) +
            (sets - 1) * integer(e['restSeconds']);
      });
  while (items.isNotEmpty && estimatedSeconds() > minutes * 60) {
    final reduced = items.reversed
        .where((e) => integer(e['sets']) > 1)
        .firstOrNull;
    if (reduced != null) {
      reduced['sets'] = integer(reduced['sets']) - 1;
    } else {
      final removed = items.removeLast();
      omitted.add("${removed['original']} · outside the time budget");
    }
  }
  if (items.isEmpty) {
    return _clarify(
      'No exercises in this routine fit the selected time and equipment.',
    );
  }
  return {
    'items': items,
    'omitted': omitted,
    'estimatedMinutes': (estimatedSeconds() / 60).ceil(),
    'minutes': minutes,
    'equipment': input['equipment'],
  };
}

String _pace(double msPerMeter) =>
    '${cardioTime((msPerMeter * 1000).round())}/km';

Json _weekly(Json input) {
  final current = (input['current'] as Map?) ?? const {};
  final previous = (input['previous'] as Map?) ?? const {};
  final sessions = integer(current['sessions']);
  final days = integer(current['days']);
  final past = integer(previous['sessions']);
  final pace = number(current['fiveKmPace']);
  final oldPace = number(previous['fiveKmPace']);
  final missed = input['missed'] as Map?;
  String count(int n) => '$n ${n == 1 ? 'session' : 'sessions'}';
  return {
    'finding': [
      'You logged ${count(sessions)} across $days training ${days == 1 ? 'day' : 'days'} this week, compared with ${count(past)} at this point last week.',
      if (pace > 0 && oldPace > 0)
        'Average pace on runs around 5 km was ${_pace(pace)} this week and ${_pace(oldPace)} last week'
            '${(pace - oldPace).abs() < 1 ? '.' : ' · ${cardioTime(((pace - oldPace).abs() * 1000).round())}/km ${pace < oldPace ? 'faster' : 'slower'}.'}',
      if (missed != null)
        'No matching session was logged for ${missed['name']}.',
    ].join(' '),
    'suggestion': missed != null
        ? missed['toDay'] != null
              ? 'Review a move to a day you often train.'
              : 'Choose a day that fits your schedule in the routine planner.'
        : sessions == 0
        ? 'Pick one session to start the week.'
        : 'Use this week’s training to plan your next session.',
    if (missed?['toDay'] != null) 'move': missed,
  };
}

Json _cardio(Json input) {
  final activity = input['activity'];
  final meters = number(input['meters']);
  final moving = integer(input['activeMillis']);
  final paused = input['autoPausedMillis'];
  final rate = meters > 0 && moving > 0 ? moving / meters : 0.0;
  final cycling = activity == 'Cycling';
  String pace(double speed) =>
      cycling ? '${(3600 / speed).toStringAsFixed(1)} km/h' : _pace(speed);
  final comparable =
      rows(input['comparisons'])
          .where(
            (w) => number(w['meters']) > 0 && number(w['activeMillis']) > 0,
          )
          .map((w) => number(w['activeMillis']) / number(w['meters']))
          .toList()
        ..sort();
  final middle = comparable.length ~/ 2;
  final benchmark = comparable.isEmpty
      ? null
      : comparable.length.isOdd
      ? comparable[middle]
      : (comparable[middle - 1] + comparable[middle]) / 2;
  final splits = rows(input['splits'])
      .where((s) => number(s['meters']) >= 990 && number(s['millis']) > 0)
      .toList();
  final shifts = <String>[];
  for (var i = 1; i < splits.length; i++) {
    final a = splits[i - 1], b = splits[i];
    if (integer(a['km']) + 1 != integer(b['km'])) continue;
    final before = number(a['millis']) / number(a['meters']);
    final after = number(b['millis']) / number(b['meters']);
    if ((after - before).abs() < 5) continue;
    shifts.add(
      'Km ${b['km']} ${after < before ? 'sped up' : 'slowed down'} to ${pace(after)} from ${pace(before)} at km ${a['km']}.',
    );
  }
  return {
    'finding':
        '$activity · ${(meters / 1000).toStringAsFixed(2)} km'
        '${rate > 0 ? ' · ${pace(rate)} average' : ''}.',
    'timing':
        'Moving time ${cardioTime(moving)} · Auto-paused ${paused is num ? cardioTime(paused.toInt()) : 'not recorded'}',
    'splitsNote': shifts.isNotEmpty
        ? shifts.take(5).join(' ')
        : splits.length >= 2
        ? 'Pace stayed within five seconds per kilometre between consecutive full splits.'
        : 'Record at least two complete kilometre splits to see where pace changed.',
    'suggestion': benchmark != null && rate > 0
        ? 'Typical pace was ${pace(benchmark)} across ${comparable.length} earlier ${comparable.length == 1 ? 'session' : 'sessions'} of this activity within 20% of this distance. '
              '${(rate - benchmark).abs() < 1 ? 'This session was about the same.' : 'This session was ${rate < benchmark ? 'faster' : 'slower'}.'}'
        : 'Save another session of this activity at a similar distance to compare.',
  };
}
