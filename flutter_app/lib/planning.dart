import 'dart:math';

import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'entry_options.dart';
export 'charts.dart';

const days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
List<String> presetNames(String name) => switch (name) {
  'Push' => [
    'Barbell Bench Press',
    'Incline Dumbbell Bench Press',
    'Dumbbell Lateral Raise',
    'Triceps Pushdown',
  ],
  'Pull' => ['Lat Pulldown', 'Barbell Row', 'Face Pull', 'Dumbbell Curl'],
  'Legs' => [
    'Barbell Back Squat',
    'Romanian Deadlift',
    'Leg Extension',
    'Standing Calf Raise',
  ],
  _ => [
    'Barbell Back Squat',
    'Barbell Bench Press',
    'Lat Pulldown',
    'Romanian Deadlift',
  ],
};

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
    final matches =
        store.catalog
            .where(
              (e) =>
                  (!favoritesOnly || favorites.contains(e['id'])) &&
                  (muscle == 'All' || e['muscle'] == muscle) &&
                  (equipment == 'All' || e['equipment'] == equipment) &&
                  [
                    e['name'],
                    e['muscle'],
                    e['equipment'],
                    e['pattern'],
                    e['secondary'],
                  ].join(' ').toLowerCase().contains(search.toLowerCase()),
            )
            .toList()
          ..sort((a, b) {
            final fa = favorites.contains(a['id']),
                fb = favorites.contains(b['id']);
            return fa == fb
                ? '${a['name']}'.compareTo('${b['name']}')
                : fa
                ? -1
                : 1;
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
                      final e = matches[i];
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
                            color: lime,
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.templateMode
            ? 'Workout template'
            : '${days[widget.day - 1]} routine',
      ),
      actions: [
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
              Text(result, style: const TextStyle(color: lime)),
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
