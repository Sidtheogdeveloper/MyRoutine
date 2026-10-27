import 'dart:math';

import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'entry_options.dart';
import 'duration_fields.dart';

class WorkoutExerciseCard extends StatelessWidget {
  final Json entry;
  final RoutineStore store;
  final VoidCallback changed, remove;
  final VoidCallback? moveUp;
  final void Function(int) complete;
  const WorkoutExerciseCard({
    super.key,
    required this.entry,
    required this.store,
    required this.changed,
    required this.remove,
    this.moveUp,
    required this.complete,
  });

  @override
  Widget build(BuildContext context) {
    final sets = entry['sets'] as List, mode = loggingMode(entry);
    final previous = store.workouts
        .expand((w) => rows(w['entries']))
        .where((e) => e['id'] == entry['id'] && loggingMode(e) == mode)
        .firstOrNull;
    final history = previous == null ? <Json>[] : rows(previous['sets']);
    final done = sets.where((s) => s['complete'] == true).length;
    final fields = switch (mode) {
      'Timed' => [('seconds', 'MIN:SEC')],
      'Cardio' => [('seconds', 'MIN:SEC'), ('distance', 'KM')],
      'Assisted' => [
        ('assistance', 'ASSIST ${store.unit.toUpperCase()}'),
        ('reps', 'REPS'),
      ],
      'Bodyweight' => [
        ('weight', 'EXTRA ${store.unit.toUpperCase()}'),
        ('reps', 'REPS'),
      ],
      _ => [('weight', store.unit.toUpperCase()), ('reps', 'REPS')],
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: .06)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${entry['name']}',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${entry['muscle']} · ${entry['equipment']}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Exercise options',
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.more_horiz, color: Colors.white60),
                itemBuilder: (c) => [
                  const PopupMenuItem(
                    value: 'settings',
                    child: Text('Exercise settings'),
                  ),
                  if (moveUp != null)
                    const PopupMenuItem(
                      value: 'up',
                      child: Text('Move exercise up'),
                    ),
                  const PopupMenuItem(
                    value: 'remove',
                    child: Text('Remove exercise'),
                  ),
                ],
                onSelected: (value) {
                  if (value == 'settings') settings(context);
                  if (value == 'up') moveUp?.call();
                  if (value == 'remove') remove();
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (c, constraints) {
              final lastColumn =
                  history.isNotEmpty &&
                  constraints.maxWidth >= 300 &&
                  MediaQuery.textScalerOf(context).scale(1) <= 1.2;
              return Column(
                children: [
                  Row(
                    children: [
                      const SizedBox(
                        width: 44,
                        child: Text(
                          'SET',
                          textAlign: TextAlign.center,
                          style: _label,
                        ),
                      ),
                      if (lastColumn)
                        const SizedBox(
                          width: 68,
                          child: Text(
                            'LAST',
                            textAlign: TextAlign.center,
                            style: _label,
                          ),
                        ),
                      for (final field in fields)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              field.$2,
                              textAlign: TextAlign.center,
                              style: _label,
                            ),
                          ),
                        ),
                      const SizedBox(
                        width: 48,
                        child: Icon(
                          Icons.check,
                          size: 15,
                          color: Colors.white54,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ...List.generate(sets.length, (index) {
                    final set = sets[index] as Json,
                        completed = set['complete'] == true;
                    final last = history.isEmpty
                        ? null
                        : history[min(index, history.length - 1)];
                    final type = '${set['type'] ?? 'Working'}',
                        metadata = [
                          if (type != 'Working') type,
                          if (number(set['rpe']) > 0)
                            'RPE ${number(set['rpe']).toStringAsFixed(1)}',
                          if (mode == 'Assisted' && number(set['weight']) > 0)
                            '+${store.weight(number(set['weight']))}',
                        ];
                    return Container(
                      key: ObjectKey(set),
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      decoration: BoxDecoration(
                        color: completed
                            ? lime.withValues(alpha: .055)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              SizedBox(
                                width: 44,
                                height: 48,
                                child: TextButton(
                                  key: ValueKey('set-details-$index'),
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    foregroundColor: completed
                                        ? lime
                                        : Colors.white60,
                                  ),
                                  onPressed: () => setDetails(context, index),
                                  child: Text(
                                    type == 'Warm-up'
                                        ? 'W'
                                        : type == 'Drop set'
                                        ? 'D'
                                        : type == 'Failure'
                                        ? 'F'
                                        : '${index + 1}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              if (lastColumn)
                                SizedBox(
                                  width: 68,
                                  child: Text(
                                    last == null
                                        ? '—'
                                        : previousLabel(mode, last),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.white54,
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              for (final field in fields)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: field.$1 == 'seconds'
                                        ? DurationValue(
                                            set: set,
                                            label:
                                                '${entry['name']} · Set ${index + 1}',
                                            changed: changed,
                                            timer: mode == 'Timed',
                                          )
                                        : CompactValue(
                                            key: ValueKey('${field.$1}-$mode'),
                                            label:
                                                'Set ${index + 1} ${field.$2.toLowerCase()}',
                                            value:
                                                field.$1 == 'weight' ||
                                                    field.$1 == 'assistance'
                                                ? store.displayWeight(
                                                    number(set[field.$1]),
                                                  )
                                                : number(set[field.$1]),
                                            decimal: [
                                              'weight',
                                              'assistance',
                                              'distance',
                                            ].contains(field.$1),
                                            completed: completed,
                                            validate: (value) {
                                              final stored =
                                                  [
                                                    'weight',
                                                    'assistance',
                                                  ].contains(field.$1)
                                                  ? store.storedWeight(value)
                                                  : value;
                                              final minimum = field.$1 == 'reps'
                                                      ? 1
                                                      : 0,
                                                  maximum =
                                                      field.$1 == 'reps' ||
                                                          field.$1 == 'distance'
                                                      ? 1000
                                                      : field.$1 == 'seconds'
                                                      ? 86400
                                                      : 10000;
                                              return stored < minimum ||
                                                      stored > maximum
                                                  ? 'Invalid'
                                                  : null;
                                            },
                                            onChanged: (value) {
                                              set[field.$1] =
                                                  [
                                                    'weight',
                                                    'assistance',
                                                  ].contains(field.$1)
                                                  ? store.storedWeight(value)
                                                  : field.$1 == 'distance'
                                                  ? value
                                                  : value.toInt();
                                              changed();
                                            },
                                          ),
                                  ),
                                ),
                              SizedBox(
                                width: 48,
                                height: 48,
                                child: IconButton(
                                  tooltip: completed
                                      ? 'Uncheck set ${index + 1}'
                                      : 'Complete set ${index + 1}',
                                  onPressed: () {
                                    if (mode == 'Timed') {
                                      stopHold(set);
                                      changed();
                                    }
                                    complete(index);
                                  },
                                  icon: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: completed
                                          ? lime
                                          : Colors.white.withValues(alpha: .04),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: completed
                                            ? lime
                                            : Colors.white24,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.check,
                                      size: 18,
                                      color: completed
                                          ? background
                                          : Colors.white54,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (metadata.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 48,
                                right: 48,
                                top: 2,
                                bottom: 2,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  metadata.join(' · '),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: purple,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                ],
              );
            },
          ),
          const SizedBox(height: 3),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () {
                    final last = sets.isEmpty
                        ? newSet(
                            reps: ['Timed', 'Cardio'].contains(mode) ? 0 : 8,
                          )
                        : Map<String, dynamic>.from(sets.last);
                    sets.add({...last, 'complete': false});
                    changed();
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add set'),
                ),
                Text(
                  '$done/${sets.length}',
                  style: TextStyle(
                    fontSize: 12,
                    color: done == sets.length && done > 0
                        ? lime
                        : Colors.white54,
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    foregroundColor: Colors.white54,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => settings(context),
                  icon: const Icon(Icons.timer_outlined, size: 15),
                  label: Text(
                    '${integer(entry['restSeconds'], integer(store.data['restSeconds'], 90))}s',
                  ),
                ),
              ],
            ),
          ),
          if (entry['superset'] != null && entry['superset'] != '')
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 8),
              child: Text(
                'Superset ${entry['superset']} · ${loggingMode(entry)}',
                style: const TextStyle(fontSize: 11, color: purple),
              ),
            )
          else if (mode != 'Strength')
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 8),
              child: Text(
                mode == 'Bodyweight' || mode == 'Assisted'
                    ? '$mode · session bodyweight ${store.weight(number(entry['bodyweight']))}'
                    : mode,
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
            ),
        ],
      ),
    );
  }

  static const _label = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: .6,
    color: Colors.white54,
  );
  String previousLabel(String mode, Json set) => switch (mode) {
    'Timed' => '${integer(set['seconds'])}s',
    'Cardio' => '${number(set['distance']).toStringAsFixed(1)} km',
    'Assisted' =>
      '${store.displayWeight(number(set['assistance'])).toStringAsFixed(1)}\n× ${integer(set['reps'])}',
    _ =>
      '${store.displayWeight(number(set['weight'])).toStringAsFixed(1)}\n× ${integer(set['reps'])}',
  };
  Future<void> settings(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.viewInsetsOf(c).bottom,
        ),
        child: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (c, set) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${entry['name']}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Logging mode, rest, supersets and progression.',
                  style: TextStyle(color: Colors.white54),
                ),
                EntryOptions(
                  entry: entry,
                  store: store,
                  changed: () {
                    changed();
                    set(() {});
                  },
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> setDetails(BuildContext context, int index) async {
    final sets = entry['sets'] as List, row = sets[index] as Json;
    var type = '${row['type'] ?? 'Working'}';
    final rpe = TextEditingController(
      text: number(row['rpe']) > 0 ? '${row['rpe']}' : '',
    );
    final extra = TextEditingController(
      text: store.displayWeight(number(row['weight'])).toStringAsFixed(1),
    );
    final form = GlobalKey<FormState>();
    ModalRoute<dynamic>? editingRoute;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) {
        editingRoute = ModalRoute.of(c);
        return StatefulBuilder(
          builder: (c, set) => Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              20 + MediaQuery.viewInsetsOf(c).bottom,
            ),
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Set ${index + 1} details',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${entry['name']}',
                      style: const TextStyle(color: Colors.white54),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final value in [
                          'Working',
                          'Warm-up',
                          'Drop set',
                          'Failure',
                        ])
                          ChoiceChip(
                            label: Text(value),
                            selected: type == value,
                            onSelected: (_) => set(() => type = value),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      controller: rpe,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'RPE (optional)',
                        hintText: 'How hard was this set? 0–10',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        final n = double.tryParse(v);
                        return n == null || !n.isFinite || n < 0 || n > 10
                            ? 'Use a number from 0 to 10'
                            : null;
                      },
                    ),
                    if (loggingMode(entry) == 'Assisted')
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextFormField(
                          controller: extra,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Additional load (${store.unit})',
                          ),
                          validator: (v) {
                            final n = double.tryParse(v ?? '');
                            return n == null ||
                                    !n.isFinite ||
                                    n < 0 ||
                                    store.storedWeight(n) > 10000
                                ? 'Enter a valid load'
                                : null;
                          },
                        ),
                      ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () {
                          if (!form.currentState!.validate()) return;
                          row['type'] = type;
                          row['rpe'] = double.tryParse(rpe.text) ?? 0;
                          if (loggingMode(entry) == 'Assisted') {
                            row['weight'] = store.storedWeight(
                              double.parse(extra.text),
                            );
                          }
                          changed();
                          Navigator.pop(c);
                        },
                        child: const Text('Save set details'),
                      ),
                    ),
                    Center(
                      child: TextButton(
                        onPressed: () {
                          sets.removeAt(index);
                          changed();
                          Navigator.pop(c);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text('Set removed'),
                              action: SnackBarAction(
                                label: 'Undo',
                                onPressed: () {
                                  if (!sets.contains(row)) {
                                    sets.insert(min(index, sets.length), row);
                                    changed();
                                  }
                                },
                              ),
                            ),
                          );
                        },
                        child: const Text(
                          'Remove set',
                          style: TextStyle(color: orange),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    await editingRoute?.completed;
    rpe.dispose();
    extra.dispose();
  }
}

class CompactValue extends StatefulWidget {
  final String label;
  final double value;
  final bool decimal, completed;
  final String? Function(double) validate;
  final void Function(double) onChanged;
  const CompactValue({
    super.key,
    required this.label,
    required this.value,
    required this.decimal,
    required this.completed,
    required this.validate,
    required this.onChanged,
  });
  @override
  State<CompactValue> createState() => _CompactValueState();
}

class _CompactValueState extends State<CompactValue> {
  late final TextEditingController controller;
  final focus = FocusNode();
  String format(double value) => widget.decimal
      ? (value == value.roundToDouble()
            ? value.toInt().toString()
            : value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), ''))
      : value.toInt().toString();
  @override
  void initState() {
    super.initState();
    controller = TextEditingController(text: format(widget.value));
  }

  @override
  void didUpdateWidget(covariant CompactValue old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !focus.hasFocus) {
      controller.text = format(widget.value);
    }
  }

  @override
  void dispose() {
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: TextFormField(
      controller: controller,
      focusNode: focus,
      keyboardType: TextInputType.numberWithOptions(decimal: widget.decimal),
      textInputAction: TextInputAction.next,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: widget.completed ? lime : Colors.white,
      ),
      onTap: () => controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      ),
      decoration: InputDecoration(
        semanticCounterText: widget.label,
        hintText: '—',
        isDense: true,
        filled: true,
        fillColor: background.withValues(alpha: .6),
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: .055)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: lime, width: 1.3),
        ),
        errorStyle: const TextStyle(fontSize: 10),
      ),
      validator: (v) {
        final n = double.tryParse(v ?? '');
        if (n == null ||
            !n.isFinite ||
            (!widget.decimal && n != n.roundToDouble())) {
          return 'Invalid';
        }
        return widget.validate(n);
      },
      onChanged: (v) {
        final n = double.tryParse(v);
        if (n != null && n.isFinite) widget.onChanged(n);
      },
      onFieldSubmitted: (_) => FocusScope.of(context).nextFocus(),
    ),
  );
}
