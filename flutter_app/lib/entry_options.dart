import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';

class EntryOptions extends StatelessWidget {
  final Json entry;
  final RoutineStore store;
  final VoidCallback changed;
  final bool editing;
  const EntryOptions({
    super.key,
    required this.entry,
    required this.store,
    required this.changed,
    this.editing = false,
  });
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ActionChip(
            label: Text('Log: ${loggingMode(entry)}'),
            onPressed: () async {
              final mode = await showDialog<String>(
                context: context,
                builder: (c) => SimpleDialog(
                  title: const Text('How do you log this movement?'),
                  children: [
                    for (final m in loggingModes)
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(c, m),
                        child: Text(m),
                      ),
                  ],
                ),
              );
              if (mode == null || !context.mounted) return;
              if (rows(entry['sets']).any((s) => s['complete'] == true) &&
                  !await confirm(
                    context,
                    'Change logging mode?',
                    'Completed sets will be unchecked. Review their values before completing them again.',
                    action: 'Change',
                  )) {
                return;
              }
              entry['mode'] = mode;
              entry['bodyweight'] = number(
                entry['bodyweight'],
                number(store.profile?['weightKg'], 70),
              );
              for (final s in entry['sets'] as List) {
                s['complete'] = false;
                s['reps'] = ['Timed', 'Cardio'].contains(mode)
                    ? 0
                    : maxReps(integer(s['reps']));
              }
              changed();
            },
          ),
          ActionChip(
            label: Text(
              entry['superset'] == null || entry['superset'] == ''
                  ? 'Superset: none'
                  : 'Superset ${entry['superset']}',
            ),
            onPressed: () async {
              final group = await showDialog<String>(
                context: context,
                builder: (c) => SimpleDialog(
                  title: const Text('Group exercises into a superset'),
                  children: [
                    for (final value in ['', 'A', 'B', 'C', 'D'])
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(c, value),
                        child: Text(value == '' ? 'No group' : 'Group $value'),
                      ),
                  ],
                ),
              );
              if (group != null) {
                entry['superset'] = group;
                changed();
              }
            },
          ),
          ActionChip(
            label: Text(
              '${integer(entry['restSeconds'], integer(store.data['restSeconds'], 90))}s rest',
            ),
            onPressed: () async {
              final seconds = await showDialog<int>(
                context: context,
                builder: (c) => SimpleDialog(
                  title: const Text('Rest after this exercise / superset'),
                  children: [
                    for (final s in [30, 60, 90, 120, 180, 300])
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(c, s),
                        child: Text('$s seconds'),
                      ),
                  ],
                ),
              );
              if (seconds != null) {
                entry['restSeconds'] = seconds;
                changed();
              }
            },
          ),
          if (!['Timed', 'Cardio'].contains(loggingMode(entry)))
            ActionChip(
              label: Text(
                '${integer(entry['repMin'], 8)}–${integer(entry['repMax'], 12)} reps · ${store.weight(number(entry['increment'], 2.5))} step',
              ),
              onPressed: () => targets(context),
            ),
        ],
      ),
      if (['Bodyweight', 'Assisted'].contains(loggingMode(entry)))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextFormField(
            key: ValueKey('bodyweight-${entry['id']}-${loggingMode(entry)}'),
            initialValue: store
                .displayWeight(
                  number(
                    entry['bodyweight'],
                    number(store.profile?['weightKg'], 70),
                  ),
                )
                .toStringAsFixed(1),
            decoration: InputDecoration(
              labelText: 'Session bodyweight (${store.unit})',
              helperText: 'Volume uses full bodyweight as an estimate.',
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) {
              final n = double.tryParse(v ?? '');
              return n == null ||
                      !n.isFinite ||
                      store.storedWeight(n) <= 0 ||
                      store.storedWeight(n) > 500
                  ? 'Enter a valid bodyweight'
                  : null;
            },
            onChanged: (v) {
              final n = double.tryParse(v);
              if (n != null && n.isFinite) {
                entry['bodyweight'] = store.storedWeight(n);
                changed();
              }
            },
          ),
        ),
      if (entry['superset'] != null && entry['superset'] != '')
        Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Complete each exercise in the group before resting.',
            style: TextStyle(color: context.insightAccent, fontSize: 12),
          ),
        ),
    ],
  );
  int maxReps(int value) => value < 1 ? 8 : value;
  Future<void> targets(BuildContext context) async {
    final low = TextEditingController(text: '${integer(entry['repMin'], 8)}'),
        high = TextEditingController(text: '${integer(entry['repMax'], 12)}'),
        step = TextEditingController(
          text: store
              .displayWeight(number(entry['increment'], 2.5))
              .toStringAsFixed(2),
        );
    final form = GlobalKey<FormState>();
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Progression preferences'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final f in [(low, 'Minimum reps'), (high, 'Maximum reps')])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextFormField(
                    controller: f.$1,
                    decoration: InputDecoration(labelText: f.$2),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      final n = int.tryParse(v ?? '');
                      return n == null || n < 1 || n > 1000
                          ? 'Use 1–1000 reps'
                          : null;
                    },
                  ),
                ),
              TextFormField(
                controller: step,
                decoration: InputDecoration(
                  labelText: 'Load / assistance step (${store.unit})',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) {
                  final n = double.tryParse(v ?? '');
                  return n == null ||
                          !n.isFinite ||
                          store.storedWeight(n) <= 0 ||
                          store.storedWeight(n) > 100
                      ? 'Enter a positive step up to ${store.displayWeight(100).toStringAsFixed(0)} ${store.unit}'
                      : null;
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Suggestions use your last working sets. Loads change only when you review and apply targets.',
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
              if (!form.currentState!.validate()) return;
              if (int.parse(high.text) < int.parse(low.text)) {
                message(c, 'Maximum reps must be at least the minimum.');
                return;
              }
              final preferences = {
                'repMin': int.parse(low.text),
                'repMax': int.parse(high.text),
                'increment': store.storedWeight(double.parse(step.text)),
              };
              entry.addAll(preferences);
              (store.data['progression'] as Map)['${entry['id']}'] =
                  preferences;
              try {
                await store.save();
                changed();
                if (c.mounted) Navigator.pop(c);
              } catch (e) {
                if (c.mounted) message(c, 'Could not save targets: $e');
              }
            },
            child: const Text('Save preferences'),
          ),
        ],
      ),
    );
    low.dispose();
    high.dispose();
    step.dispose();
  }
}

Future<bool> reviewTargets(
  BuildContext context,
  RoutineStore store,
  Json session,
) async {
  final source = rows(session['entries']);
  final suggestions = <int, Json>{};
  for (var i = 0; i < source.length; i++) {
    final next = progressionSuggestion(source[i], store.workouts);
    if (next != null) suggestions[i] = next;
  }
  if (suggestions.isEmpty) {
    message(
      context,
      'Log a session with consistent working-set loads to get suggestions.',
    );
    return false;
  }
  final selected = suggestions.keys.toSet();
  return await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, set) => AlertDialog(
            title: const Text('Review next-session targets'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'These are editable suggestions based on your last working sets. Use your judgment and adjust as needed.',
                    ),
                    ...suggestions.entries.map((item) {
                      final e = item.value,
                          first = rows(e['sets'])
                              .where((s) => s['type'] != 'Warm-up')
                              .firstOrNull;
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${e['name']}'),
                        subtitle: Text(
                          '${e['suggestion']}\n${first == null ? '' : setDescription(e, first, store.weight)}',
                        ),
                        value: selected.contains(item.key),
                        onChanged: (v) => set(() {
                          if (v == true) {
                            selected.add(item.key);
                          } else {
                            selected.remove(item.key);
                          }
                        }),
                      );
                    }),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Keep current targets'),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () {
                        for (final i in selected) {
                          (session['entries'] as List)[i] = suggestions[i];
                        }
                        Navigator.pop(c, true);
                      },
                child: const Text('Apply selected'),
              ),
            ],
          ),
        ),
      ) ??
      false;
}
