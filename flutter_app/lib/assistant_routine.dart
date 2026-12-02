import 'package:flutter/material.dart';

import 'cloud_service.dart';
import 'duration_fields.dart';
import 'models.dart';
import 'online_workout_ai.dart';
import 'ranked_search.dart';
import 'store.dart';

String _routineMode(Json exercise) =>
    exercise['mode'] == null &&
        exercise['equipment'] == 'Bodyweight' &&
        loggingMode(exercise) == 'Strength'
    ? 'Bodyweight'
    : loggingMode(exercise);

int _target(dynamic value, int fallback, int low, int high) =>
    value is num && value.isFinite ? value.toInt().clamp(low, high) : fallback;

/// A proposal only: generating a plan never changes saved training data.
Future<Json> createAssistantRoutine(
  BuildContext context,
  RoutineStore store,
  String request, {
  int? minutes,
  String? equipment,
  int? daysPerWeek,
}) async {
  final requestedMinutes = RegExp(
    r'\b(\d{1,3})\s*(?:min|minute)s?\b',
    caseSensitive: false,
  ).firstMatch(request);
  final time = (minutes ?? int.tryParse(requestedMinutes?.group(1) ?? '') ?? 25)
      .clamp(5, 120);
  final gear =
      equipment ??
      (RegExp(
            r'no equipment|without equipment|bodyweight|at home',
            caseSensitive: false,
          ).hasMatch(request)
          ? 'Bodyweight'
          : 'Any equipment');
  final catalog = assistantRoutineChoices(store, request, gear);
  final reply = await requestWorkoutAi(context, 'createRoutine', {
    'text': request,
    'minutes': time,
    'equipment': gear,
    if (daysPerWeek != null) 'daysPerWeek': daysPerWeek.clamp(1, 7),
    'choices': [
      for (final e in catalog)
        {
          'id': e['id'],
          'name': e['name'],
          'mode': _routineMode(e),
          'equipment': e['equipment'],
          'muscle': e['muscle'],
        },
    ],
  });
  final preferences = <String, dynamic>{'minutes': time, 'equipment': gear};
  if (reply.value case final Json value) {
    if (value['clarify'] is String) return {...value, ...preferences};
    return {
      ...validateAssistantRoutine(store, value),
      ...preferences,
      'source': 'Online AI',
    };
  }
  return {
    ...offlineAssistantRoutine(store, request, minutes: time, equipment: gear),
    ...preferences,
    'source': 'Built-in plan',
    'aiNote': 'Online routine generation is unavailable right now.',
  };
}

List<Json> assistantRoutineChoices(
  RoutineStore store,
  String request,
  String equipment,
) {
  final search = RankedSearch(request);
  final keywords = RegExp(r'[a-zA-Z]{3,}')
      .allMatches(request)
      .take(20)
      .map((match) => RankedSearch(match.group(0)!))
      .toList();
  final gear = equipment.toLowerCase();
  final selected =
      store.catalog
          .where(
            (e) =>
                e['id'] is num &&
                loggingMode(e) != 'Cardio' &&
                (gear == 'any equipment' ||
                    '${e['equipment']}'
                        .toLowerCase()
                        .split(';')
                        .every((part) => part == 'bodyweight' || part == gear)),
          )
          .map((e) {
            final text =
                '${e['name']} ${e['muscle']} ${e['secondary']} ${e['equipment']}';
            return (
              entry: e,
              score:
                  search.score(text) +
                  keywords.fold<int>(0, (sum, word) => sum + word.score(text)),
            );
          })
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));
  return selected.take(150).map((e) => e.entry).toList();
}

/// Rebuild every exercise from the local catalog; remote metadata is untrusted.
Json validateAssistantRoutine(RoutineStore store, Json response) {
  final catalog = {for (final e in store.catalog) e['id']: e};
  final entries = <Json>[];
  final seen = <Object?>{};
  var skipped = false;
  final raw = response['items'];
  if (raw is List) {
    for (final value in raw.take(12)) {
      if (value is! Map) {
        skipped = true;
        continue;
      }
      final exercise = catalog[value['exerciseId']];
      if (exercise == null ||
          loggingMode(exercise) == 'Cardio' ||
          !seen.add(exercise['id'])) {
        skipped = true;
        continue;
      }
      final timed = _routineMode(exercise) == 'Timed';
      final count = _target(value['sets'], 2, 1, 5);
      final reps = _target(value['reps'], 10, 1, 30);
      final seconds = _target(value['seconds'], 30, 5, 120);
      entries.add({
        ...copyJson(exercise),
        'mode': _routineMode(exercise),
        'restSeconds': 60,
        'repMin': 8,
        'repMax': 12,
        'increment': 2.5,
        'sets': [
          for (var i = 0; i < count; i++)
            {
              'type': 'Working',
              'weight': 0.0,
              'reps': timed ? 0 : reps,
              'seconds': timed ? seconds : 0,
              'complete': false,
            },
        ],
      });
    }
  }
  final prepared = store.prepare(entries);
  validateEntries(prepared);
  if (prepared.isEmpty) {
    return {
      'clarify': 'No supported exercises were returned. Try a more specific request or generate again.',
    };
  }
  return {
    'name':
        response['name'] is String && '${response['name']}'.trim().isNotEmpty
        ? '${response['name']}'.trim().characters.take(80).toString()
        : 'My assistant workout',
    'finding': response['finding'] is String
        ? response['finding']
        : 'A starting plan based on your request.',
    'suggestion': response['suggestion'] is String
        ? response['suggestion']
        : 'Review the movements and targets before saving.',
    'items': raw,
    'entries': prepared,
    if (skipped) 'validationNote': 'Unsupported or duplicate exercises were left out. Review the remaining plan.',
  };
}

Json offlineAssistantRoutine(
  RoutineStore store,
  String request, {
  int minutes = 25,
  String equipment = 'Bodyweight',
}) {
  final core = RegExp(
    r'\b(core|abs|abdominal|abdominals)\b',
    caseSensitive: false,
  );
  if (!core.hasMatch(request)) {
    return {
      'clarify': 'Connect to the internet and sign in to create a new plan for this goal. Offline, I can suggest a basic bodyweight core workout.',
    };
  }
  const names = ['Dead Bug', 'Bird Dog', 'Plank', 'Reverse Crunch'];
  final available = store.catalog.where(
    (e) =>
        names.contains(e['name']) &&
        e['equipment'] == 'Bodyweight' &&
        ['Bodyweight', 'Timed'].contains(_routineMode(e)),
  );
  if (available.length < 2) {
    return {
      'clarify': 'The core exercise catalog is unavailable. Connect and try again after loading the exercise library.',
    };
  }
  return validateAssistantRoutine(store, {
    'name': 'Bodyweight core foundations',
    'finding': 'Core training builds muscle. Visible abs also depend on overall body composition and genetics. Ab exercises cannot selectively reduce belly fat. Here’s a fixed starting plan from your built-in exercise library.',
    'suggestion': 'Start with controlled movements and comfortable holds; stop if anything hurts. Rest about a minute between sets. The session may finish before your time target.',
    'items': [
      for (final name in names)
        for (final e in available.where((e) => e['name'] == name))
          {
            'exerciseId': e['id'],
            'sets': minutes < 15 ? 1 : 2,
            'reps': 8,
            'seconds': 20,
          },
    ],
  });
}

class AssistantRoutineResult extends StatefulWidget {
  const AssistantRoutineResult({
    super.key,
    required this.store,
    required this.response,
    required this.request,
  });
  final RoutineStore store;
  final Json response;
  final String request;

  @override
  State<AssistantRoutineResult> createState() => _AssistantRoutineResultState();
}

class _AssistantRoutineResultState extends State<AssistantRoutineResult> {
  late Json response = copyJson(widget.response);
  late final TextEditingController name = TextEditingController(
    text: '${response['name'] ?? 'My workout'}',
  );
  late int minutes = integer(response['minutes'], 25).clamp(5, 120);
  late String equipment = '${response['equipment'] ?? 'Any equipment'}';
  bool busy = false, saved = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _regenerate() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final next = await createAssistantRoutine(
        context,
        widget.store,
        widget.request,
        minutes: minutes,
        equipment: equipment,
      );
      if (!mounted) return;
      setState(() {
        response = next;
        name.text = '${next['name'] ?? 'My workout'}';
        saved = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = cloudError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Give this workout a name before saving.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.store.saveTemplate({
        'name': name.text.trim(),
        'entries': widget.store.prepare(rows(response['entries'])),
      });
      if (mounted) setState(() => saved = true);
    } catch (e) {
      if (mounted) setState(() => error = cloudError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _adjust(Json entry, String key, int delta) {
    final sets = rows(entry['sets']);
    if (key == 'sets') {
      if (delta > 0 && sets.length < 5) sets.add(copyJson(sets.last));
      if (delta < 0 && sets.length > 1) sets.removeLast();
    } else {
      for (final set in sets) {
        set[key] = (integer(set[key]) + delta).clamp(
          key == 'seconds' ? 5 : 1,
          key == 'seconds' ? 120 : 30,
        );
      }
    }
    entry['sets'] = sets;
    setState(() {});
  }

  Widget _stepper(
    Json entry,
    String key,
    String label,
    String value,
    int delta,
  ) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Decrease $label for ${entry['name']}',
        onPressed: busy || saved ? null : () => _adjust(entry, key, -delta),
        icon: const Icon(Icons.remove_circle_outline),
      ),
      Text(value, semanticsLabel: '$label: $value'),
      IconButton(
        tooltip: 'Increase $label for ${entry['name']}',
        onPressed: busy || saved ? null : () => _adjust(entry, key, delta),
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    // Keep the original maps so editing a row changes the reviewed proposal.
    final entries = (response['entries'] as List? ?? []).cast<Json>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (response['finding'] case final String finding) Text(finding),
        if (response['suggestion'] case final String suggestion)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(suggestion),
          ),
        for (final key in ['aiNote', 'validationNote'])
          if (response[key] case final String note)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(note, style: Theme.of(context).textTheme.bodySmall),
            ),
        const SizedBox(height: 16),
        Text('Make it yours', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          initialValue: minutes,
          decoration: const InputDecoration(labelText: 'Time available'),
          items:
              ({5, 10, 15, 20, 25, 30, 45, 60, 90, 120, minutes}.toList()
                    ..sort())
                  .map(
                    (m) =>
                        DropdownMenuItem(value: m, child: Text('$m minutes')),
                  )
                  .toList(),
          onChanged: busy ? null : (m) => setState(() => minutes = m!),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: equipment,
          decoration: const InputDecoration(labelText: 'Available equipment'),
          items: {
            'Any equipment',
            'Bodyweight',
            'Dumbbell',
            'Barbell',
            'Machine',
            equipment,
          }.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: busy ? null : (e) => setState(() => equipment = e!),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: busy ? null : _regenerate,
          icon: const Icon(Icons.refresh),
          label: const Text('Generate with these preferences'),
        ),
        if (busy) const LinearProgressIndicator(),
        if (response['clarify'] case final String clarify)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(clarify),
          ),
        if (entries.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextField(
            controller: name,
            enabled: !busy && !saved,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Workout name'),
          ),
          for (final entry in entries)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${entry['name']}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text('${entry['equipment']} · ${entry['muscle']}'),
                    Wrap(
                      spacing: 8,
                      children: [
                        _stepper(
                          entry,
                          'sets',
                          'sets',
                          '${rows(entry['sets']).length} sets',
                          1,
                        ),
                        if (loggingMode(entry) == 'Timed')
                          _stepper(
                            entry,
                            'seconds',
                            'hold duration',
                            friendlyDuration(
                              integer(rows(entry['sets']).first['seconds']),
                            ),
                            5,
                          )
                        else
                          _stepper(
                            entry,
                            'reps',
                            'repetitions',
                            '${integer(rows(entry['sets']).first['reps'])} reps',
                            1,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'Review the plan before saving. Set a comfortable load when you start training.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: busy || saved ? null : _save,
            icon: Icon(saved ? Icons.check : Icons.bookmark_add_outlined),
            label: Text(
              saved ? 'Saved in workout templates' : 'Save workout template',
            ),
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
