import 'dart:math';

import 'package:flutter/material.dart';

import 'models.dart';
import 'ranked_search.dart';
import 'ai_features.dart';
import 'workout_ai.dart';
import 'online_workout_ai.dart';
import 'store.dart';
import 'theme.dart';
import 'entry_options.dart';
export 'charts.dart';

Future<List<Json>?> previewRoutineAdaptation(
  BuildContext context,
  RoutineStore store,
  List<Json> entries, {
  bool today = false,
  String request = '',
}) {
  final catalog = {for (final e in store.catalog) integer(e['id']): e};
  final allowedEquipment =
      catalog.values
          .map((e) => e['equipment'])
          .whereType<String>()
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  if (allowedEquipment.isEmpty) return Future.value(null);
  var selected = allowedEquipment.contains('Dumbbell')
      ? 'Dumbbell'
      : allowedEquipment.first;
  var minutes = 30;
  final sources = [
    for (var index = 0; index < entries.length; index++)
      {
        ...aiChoices([entries[index]]).single,
        'index': index,
        'sets': rows(entries[index]['sets']).length,
        'reps': integer(rows(entries[index]['sets']).firstOrNull?['reps'], 8),
        'restSeconds': integer(
          entries[index]['restSeconds'],
          integer(store.data['restSeconds'], 90),
        ),
        'workSeconds': rows(entries[index]['sets']).fold<int>(
          0,
          (maxSeconds, s) => max(maxSeconds, integer(s['seconds'])),
        ),
      },
  ];
  return showModalBottomSheet<List<Json>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, redraw) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * .85,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            20 + MediaQuery.viewInsetsOf(sheet).bottom,
          ),
          children: [
            Section(today ? 'Adapt today’s workout' : 'Adapt this routine'),
            DropdownButtonFormField<int>(
              initialValue: minutes,
              decoration: const InputDecoration(labelText: 'Minutes'),
              items: [
                for (final v in [10, 15, 20, 30, 45, 60, 90])
                  DropdownMenuItem(value: v, child: Text('$v')),
              ],
              onChanged: (v) => redraw(() => minutes = v ?? minutes),
            ),
            DropdownButtonFormField<String>(
              initialValue: selected,
              decoration: const InputDecoration(labelText: 'Equipment'),
              items: [
                for (final v in allowedEquipment)
                  DropdownMenuItem(value: v, child: Text(v)),
              ],
              onChanged: (v) => redraw(() => selected = v ?? selected),
            ),
            const SizedBox(height: 12),
            AiAction(
              key: ValueKey((minutes, selected)),
              title: 'Preview adaptation',
              typed: true,
              optionalQuery: true,
              initialQuery: request,
              queryLabel: 'Describe your constraints',
              queryHint: 'I have 30 minutes and only dumbbells today',
              answer: (request) {
                final constraints = routineConstraints(
                  request,
                  allowedEquipment,
                  minutes,
                  selected,
                );
                if (constraints['clarify'] case final String message) {
                  throw FormatException(message);
                }
                return workoutAdviceOnline(sheet, 'routine', {
                  ...constraints,
                  'text': request,
                  'entries': sources,
                  'choices': aiChoices(
                    catalog.values.where(
                      (e) => e['equipment'] == constraints['equipment'],
                    ),
                  ),
                });
              },
              result: (value) {
                final items = rows(value['items']);
                final adapted = <Json>[];
                for (final item in items) {
                  final source = entries[integer(item['sourceIndex'])];
                  final exercise = catalog[integer(item['exerciseId'])]!;
                  final sets = integer(item['sets']);
                  final kept = item['kept'] == true;
                  final entry = kept
                      ? copyJson(source)
                      : store.entry(
                          exercise,
                          sets: sets,
                          reps:
                              [
                                'Timed',
                                'Cardio',
                              ].contains(loggingMode(exercise))
                              ? 0
                              : integer(item['reps']),
                        );
                  final sourceSets = rows(entry['sets']);
                  entry['sets'] = List.generate(
                    sets,
                    (i) => i < sourceSets.length ? sourceSets[i] : newSet(),
                  );
                  entry['restSeconds'] = item['restSeconds'];
                  adapted.add(entry);
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'About ${value['estimatedMinutes']} of ${value['minutes']} min · ${value['equipment']}',
                      style: Theme.of(sheet).textTheme.titleMedium,
                    ),
                    const Text(
                      'Estimate includes a short warm-up and your rest intervals.',
                    ),
                    for (final item in items)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          item['kept'] == true
                              ? "${item['name']} · ${item['sets']} sets"
                              : "${item['original']} → ${item['name']} · ${item['sets']} sets",
                        ),
                        subtitle: Text(item['reason'] as String),
                      ),
                    for (final skipped in value['omitted'] as List)
                      Text('Skipped $skipped'),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: () =>
                          Navigator.pop(sheet, store.prepare(adapted)),
                      child: Text(
                        today ? 'Start adapted workout' : 'Use in editor',
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

const days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

class _PresetExercise {
  const _PresetExercise(
    this.name, {
    this.sets = 3,
    this.reps = 8,
    this.bodyweight = false,
    this.seconds = 0,
  });

  final String name;
  final int sets, reps, seconds;
  final bool bodyweight;
}

const _workoutPresets = <String, List<_PresetExercise>>{
  'Push': [
    _PresetExercise('Barbell Bench Press'),
    _PresetExercise('Incline Dumbbell Bench Press'),
    _PresetExercise('Dumbbell Lateral Raise'),
    _PresetExercise('Triceps Pushdown'),
  ],
  'Pull': [
    _PresetExercise('Lat Pulldown'),
    _PresetExercise('Barbell Row'),
    _PresetExercise('Face Pull'),
    _PresetExercise('Dumbbell Curl'),
  ],
  'Legs': [
    _PresetExercise('Barbell Back Squat'),
    _PresetExercise('Romanian Deadlift'),
    _PresetExercise('Leg Extension'),
    _PresetExercise('Standing Calf Raise'),
  ],
  'Full body': [
    _PresetExercise('Barbell Back Squat'),
    _PresetExercise('Barbell Bench Press'),
    _PresetExercise('Lat Pulldown'),
    _PresetExercise('Romanian Deadlift'),
  ],
  'Dumbbell only': [
    _PresetExercise('Goblet Squat', reps: 10),
    _PresetExercise('One-Arm Dumbbell Row', reps: 10),
    _PresetExercise('Dumbbell Romanian Deadlift', reps: 10),
    _PresetExercise('Dumbbell Shoulder Press', reps: 10),
  ],
  'Bodyweight': [
    _PresetExercise('Push-Up', sets: 2, bodyweight: true),
    _PresetExercise('Split Squat', sets: 2, bodyweight: true),
    _PresetExercise('Glute Bridge', sets: 2, reps: 12, bodyweight: true),
    _PresetExercise('Dead Bug', sets: 2, bodyweight: true),
  ],
  'Core & holds': [
    _PresetExercise('Bird Dog', sets: 2, bodyweight: true),
    _PresetExercise('Dead Bug', sets: 2, bodyweight: true),
    _PresetExercise('Plank', sets: 2, seconds: 30),
    _PresetExercise('Side Plank', sets: 2, seconds: 20),
  ],
  'Upper body': [
    _PresetExercise('Barbell Bench Press'),
    _PresetExercise('Dumbbell Row'),
    _PresetExercise('Dumbbell Shoulder Press'),
    _PresetExercise('Lat Pulldown'),
  ],
};

Iterable<String> get workoutPresetNames => _workoutPresets.keys;

List<Json> presetEntries(RoutineStore store, String name) {
  final catalog = <String, Json>{};
  for (final exercise in [...store.catalog, ...store.exercises]) {
    catalog.putIfAbsent(
      '${exercise['name']}'.trim().toLowerCase(),
      () => exercise,
    );
  }
  final entries = <Json>[];
  for (final exercise in _workoutPresets[name] ?? const <_PresetExercise>[]) {
    final source = catalog[exercise.name.toLowerCase()];
    if (source == null) continue;
    final timed = exercise.seconds > 0;
    final entry = store.entry(
      source,
      sets: exercise.sets,
      reps: timed ? 0 : exercise.reps,
    );
    if (exercise.bodyweight || timed) {
      entry['mode'] = timed ? 'Timed' : 'Bodyweight';
      entry['sets'] = [
        for (final set in rows(entry['sets']))
          {...set, 'weight': 0.0, 'seconds': exercise.seconds},
      ];
    }
    entries.add(entry);
  }
  return entries;
}

class LibraryScreen extends StatefulWidget {
  final RoutineStore store;
  final bool picking;
  const LibraryScreen({super.key, required this.store, this.picking = false});
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String search = '', muscle = 'All', equipment = 'All';
  bool favoritesOnly = false;
  RoutineStore get store => widget.store;
  @override
  Widget build(BuildContext context) {
    final favorites = store.data['favorites'] as List;
    final ranking = RankedSearch(search);
    final matches =
        [
          for (final exercise in store.catalog)
            if ((!favoritesOnly || favorites.contains(exercise['id'])) &&
                (muscle == 'All' || exercise['muscle'] == muscle) &&
                (equipment == 'All' || exercise['equipment'] == equipment))
              (
                exercise: exercise,
                name: '${exercise['name']}',
                favorite: favorites.contains(exercise['id']),
                score: ranking.score(
                  '${exercise['name']}',
                  exerciseSearchText(exercise),
                ),
              ),
        ].where((match) => match.score > 0).toList()..sort((a, b) {
          final score = b.score.compareTo(a.score);
          if (score != 0) return score;
          if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
          return a.name.compareTo(b.name);
        });
    final muscles = store.catalog.map((e) => '${e['muscle']}').toSet().toList()
      ..sort();
    final equipmentList =
        store.catalog.map((e) => '${e['equipment']}').toSet().toList()..sort();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.picking ? 'Add exercise' : 'Exercise library'),
        actions: [
          IconButton(
            tooltip: 'Create exercise',
            onPressed: customExercise,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search exercises, muscles, equipment',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) => setState(() => search = v),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: muscle,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Muscle'),
                        items: ['All', ...muscles]
                            .map(
                              (m) => DropdownMenuItem(
                                value: m,
                                child: Text(m, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => muscle = v!),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: equipment,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Equipment',
                        ),
                        items: ['All', ...equipmentList]
                            .map(
                              (m) => DropdownMenuItem(
                                value: m,
                                child: Text(m, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => equipment = v!),
                      ),
                    ),
                  ],
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Favorites only · ${matches.length} results'),
                  value: favoritesOnly,
                  onChanged: (v) => setState(() => favoritesOnly = v!),
                ),
              ],
            ),
          ),
          Expanded(
            child: matches.isEmpty
                ? const Center(child: Text('No matches. Try another search.'))
                : ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (c, i) {
                      final e = matches[i].exercise;
                      return ListTile(
                        title: Text('${e['name']}'),
                        subtitle: Text('${e['muscle']} · ${e['equipment']}'),
                        trailing: IconButton(
                          tooltip: favorites.contains(e['id'])
                              ? 'Remove favorite'
                              : 'Favorite exercise',
                          icon: Icon(
                            favorites.contains(e['id'])
                                ? Icons.star
                                : Icons.star_outline,
                            color: context.trainingAccent,
                          ),
                          onPressed: () async {
                            if (favorites.contains(e['id'])) {
                              favorites.remove(e['id']);
                            } else {
                              favorites.add(e['id']);
                            }
                            await store.save();
                            if (mounted) setState(() {});
                          },
                        ),
                        onTap: () {
                          if (widget.picking) {
                            Navigator.pop(context, e);
                          } else {
                            showDialog<void>(
                              context: context,
                              builder: (c) => AlertDialog(
                                title: Text('${e['name']}'),
                                content: Text(
                                  'Primary muscle: ${e['muscle']}\nSecondary: ${e['secondary']}\nMovement: ${e['pattern']}\nEquipment: ${e['equipment']}\nType: ${e['type']}\nDifficulty: ${e['difficulty']}\nUnilateral: ${e['unilateral'] == true ? 'Yes' : 'No'}',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(c),
                                    child: const Text('Done'),
                                  ),
                                ],
                              ),
                            );
                          }
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> customExercise() async {
    final name = TextEditingController(),
        muscleController = TextEditingController(),
        equipmentController = TextEditingController();
    var type = 'Compound', mode = 'Strength';
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Create exercise'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final f in [
                  (name, 'Exercise name'),
                  (muscleController, 'Primary muscle'),
                  (equipmentController, 'Equipment'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: f.$1,
                      decoration: InputDecoration(labelText: f.$2),
                    ),
                  ),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Movement type'),
                  items: ['Compound', 'Isolation', 'Isometric', 'Cardio']
                      .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                      .toList(),
                  onChanged: (v) => set(() => type = v!),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: 'Logging mode'),
                  items: loggingModes
                      .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                      .toList(),
                  onChanged: (v) => set(() => mode = v!),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (name.text.trim().isEmpty ||
                    muscleController.text.trim().isEmpty) {
                  message(c, 'Name and primary muscle are required');
                  return;
                }
                final catalog = store.catalog;
                final id =
                    catalog.fold<int>(0, (v, e) => max(v, integer(e['id']))) +
                    1;
                catalog.add({
                  'id': id,
                  'name': name.text.trim(),
                  'muscle': muscleController.text.trim(),
                  'equipment': equipmentController.text.trim(),
                  'type': type,
                  'mode': mode,
                  'difficulty': 'Custom',
                  'pattern': '',
                  'secondary': '',
                  'unilateral': false,
                });
                await store.update('catalog', catalog);
                if (c.mounted) Navigator.pop(c);
                if (mounted) setState(() {});
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    muscleController.dispose();
    equipmentController.dispose();
  }
}

class RoutineEditor extends StatefulWidget {
  final RoutineStore store;
  final int day;
  final bool templateMode;
  final Json? template;
  const RoutineEditor({
    super.key,
    required this.store,
    required this.day,
    this.templateMode = false,
    this.template,
  });
  @override
  State<RoutineEditor> createState() => _RoutineEditorState();
}

class _RoutineEditorState extends State<RoutineEditor> {
  late Json routine;
  late TextEditingController name;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    routine = copyJson(
      (widget.templateMode
              ? widget.template
              : widget.store.routine(widget.day)) ??
          {'name': '', 'rest': false, 'entries': <Json>[]},
    );
    name = TextEditingController(text: '${routine['name']}');
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> adaptRoutine() async {
    final proposed = await previewRoutineAdaptation(
      context,
      widget.store,
      rows(routine['entries']),
    );
    if (!mounted || proposed == null) return;
    setState(() {
      routine['entries'] = proposed;
      routine['rest'] = false;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.templateMode
            ? 'Workout template'
            : '${days[widget.day - 1]} routine',
      ),
      actions: [
        IconButton(
          onPressed: saving ? null : adaptRoutine,
          icon: const Icon(Icons.auto_awesome),
          tooltip: 'Adapt routine',
        ),
        TextButton(onPressed: saving ? null : save, child: const Text('Save')),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Routine name'),
        ),
        if (!widget.templateMode)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Recovery day'),
            value: routine['rest'] == true,
            onChanged: (v) => setState(() => routine['rest'] = v),
          ),
        if (routine['rest'] != true) ...[
          ...List.generate((routine['entries'] as List).length, (i) {
            final e = (routine['entries'] as List)[i] as Json,
                sets = rows(e['sets']);
            return Panel(
              key: ObjectKey(e),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${e['name']}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Move up',
                        onPressed: i == 0
                            ? null
                            : () => setState(() {
                                final list = routine['entries'] as List;
                                final item = list.removeAt(i);
                                list.insert(i - 1, item);
                              }),
                        icon: const Icon(Icons.arrow_upward),
                      ),
                      IconButton(
                        tooltip: 'Remove exercise',
                        onPressed: () => setState(
                          () => (routine['entries'] as List).removeAt(i),
                        ),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text('Sets'),
                      IconButton(
                        tooltip: 'Fewer sets',
                        onPressed: sets.length <= 1
                            ? null
                            : () => setState(
                                () => (e['sets'] as List).removeLast(),
                              ),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${sets.length}'),
                      IconButton(
                        tooltip: 'More sets',
                        onPressed: sets.length >= 30
                            ? null
                            : () => setState(
                                () => (e['sets'] as List).add(
                                  newSet(
                                    reps: sets.isEmpty
                                        ? 8
                                        : integer(sets.first['reps']),
                                  ),
                                ),
                              ),
                        icon: const Icon(Icons.add),
                      ),
                      const Spacer(),
                      const Text('Reps'),
                      IconButton(
                        tooltip: 'Fewer reps',
                        onPressed:
                            sets.isEmpty || integer(sets.first['reps']) <= 1
                            ? null
                            : () => setState(() {
                                for (final s in e['sets'] as List) {
                                  s['reps'] = integer(s['reps']) - 1;
                                }
                              }),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${sets.isEmpty ? 8 : sets.first['reps']}'),
                      IconButton(
                        tooltip: 'More reps',
                        onPressed: () => setState(() {
                          for (final s in e['sets'] as List) {
                            s['reps'] = integer(s['reps']) + 1;
                          }
                        }),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  EntryOptions(
                    entry: e,
                    store: widget.store,
                    changed: () => setState(() {}),
                  ),
                ],
              ),
            );
          }),
          OutlinedButton.icon(
            onPressed: () async {
              final e = await Navigator.push<Json>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      LibraryScreen(store: widget.store, picking: true),
                ),
              );
              if (e != null) {
                setState(
                  () => (routine['entries'] as List).add(
                    widget.store.entry(e, reps: 10),
                  ),
                );
              }
            },
            icon: const Icon(Icons.add),
            label: const Text('Add exercise'),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton(
          onPressed: saving ? null : save,
          child: Text(widget.templateMode ? 'Save template' : 'Save routine'),
        ),
        const SizedBox(height: 12),
        if (!widget.templateMode)
          OutlinedButton(
            onPressed: saving
                ? null
                : () async {
                    if (name.text.trim().isEmpty ||
                        (routine['entries'] as List).isEmpty) {
                      message(
                        context,
                        'Name the routine and add an exercise first.',
                      );
                      return;
                    }
                    final template = copyJson(routine)
                      ..['name'] = name.text.trim();
                    template.remove('id');
                    await widget.store.saveTemplate(template);
                    if (context.mounted) {
                      message(context, 'Reusable template saved');
                    }
                  },
            child: const Text('Save as reusable template'),
          ),
        OutlinedButton(
          onPressed: () async {
            final day = await showDialog<int>(
              context: context,
              builder: (c) => SimpleDialog(
                title: const Text('Copy routine to another day'),
                children: List.generate(
                  7,
                  (i) => SimpleDialogOption(
                    onPressed: () => Navigator.pop(c, i + 1),
                    child: Text(days[i]),
                  ),
                ),
              ),
            );
            if (day != null) await save(copyDay: day);
          },
          child: const Text('Save a copy to another day'),
        ),
      ],
    ),
  );
  Future<void> save({int? copyDay}) async {
    if (routine['rest'] != true &&
        (name.text.trim().isEmpty || (routine['entries'] as List).isEmpty)) {
      message(
        context,
        'Name your routine and add an exercise, or choose a recovery day.',
      );
      return;
    }
    routine['name'] = name.text.trim().isEmpty ? 'Rest day' : name.text.trim();
    setState(() => saving = true);
    try {
      validateEntries(routine['entries']);
      if (widget.templateMode && copyDay == null) {
        await widget.store.saveTemplate(routine);
      } else {
        (widget.store.data['routines'] as Map)['${copyDay ?? widget.day}'] =
            copyJson(routine);
        await widget.store.save();
      }
      if (mounted) {
        if (copyDay != null) {
          message(context, 'Copied to ${days[copyDay - 1]}');
          setState(() => saving = false);
        } else {
          Navigator.pop(context);
        }
      }
    } catch (e) {
      if (mounted) {
        message(context, 'Could not save: $e');
        setState(() => saving = false);
      }
    }
  }
}

Future<void> plates(BuildContext context, RoutineStore store) async {
  final target = TextEditingController(text: '60'),
      bar = TextEditingController(text: '20');
  String result = '';
  void compute(StateSetter set) {
    final t = double.tryParse(target.text), b = double.tryParse(bar.text);
    if (t == null ||
        b == null ||
        !t.isFinite ||
        !b.isFinite ||
        t < b ||
        b < 0 ||
        t > 10000) {
      set(() => result = 'Enter a valid target at least as heavy as the bar.');
      return;
    }
    var remaining = (t - b) / 2;
    final allocated = <String>[];
    for (final size in [25.0, 20.0, 15.0, 10.0, 5.0, 2.5, 1.25]) {
      final count = ((remaining + .0001) / size).floor();
      if (count > 0) {
        allocated.add('$count × $size kg');
        remaining -= count * size;
      }
    }
    set(
      () => result =
          '${allocated.isEmpty ? 'Bar only' : allocated.join(' + ')}\nOn each side\n${remaining > .01 ? '${(remaining * 2).toStringAsFixed(2)} kg cannot be allocated' : 'Target reached'}',
    );
  }

  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        if (result.isEmpty) compute((fn) => fn());
        return AlertDialog(
          title: const Text('Plate calculator'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Standard kg plates · assumes unlimited inventory'),
              const SizedBox(height: 12),
              TextField(
                controller: target,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Total target (kg)',
                ),
                onChanged: (_) => compute(set),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: bar,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Bar weight (kg)'),
                onChanged: (_) => compute(set),
              ),
              const SizedBox(height: 20),
              Text(result, style: TextStyle(color: context.trainingAccent)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Done'),
            ),
          ],
        );
      },
    ),
  );
  target.dispose();
  bar.dispose();
}
