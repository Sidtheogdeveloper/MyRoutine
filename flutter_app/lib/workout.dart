import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'models.dart';
import 'ai_features.dart';
import 'store.dart';
import 'theme.dart';
import 'planning.dart';
import 'entry_options.dart';
import 'workout_rows.dart';
import 'online_workout_ai.dart';
import 'duration_fields.dart';

class WorkoutScreen extends StatefulWidget {
  final RoutineStore store;
  final Json? editing;
  const WorkoutScreen({super.key, required this.store, this.editing});
  @override
  State<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends State<WorkoutScreen>
    with WidgetsBindingObserver {
  late Json session;
  late Timer timer;
  Json? expandedEntry;
  bool saving = false, leaving = false;
  bool foreground = true;
  String? nextExercise;
  RoutineStore get store => widget.store;
  List<Json> get entries => rows(session['entries']);
  int get remaining =>
      ((integer(session['rest']) - DateTime.now().millisecondsSinceEpoch) /
              1000)
          .ceil()
          .clamp(0, 3600);
  @override
  void initState() {
    super.initState();
    session = copyJson(widget.editing ?? store.draft!);
    if ((session['entries'] as List).isNotEmpty) {
      expandedEntry = exerciseAt(0);
    }
    if (widget.editing == null && integer(session['pausedAt']) > 0) {
      session['pausedMillis'] =
          integer(session['pausedMillis']) +
          DateTime.now().millisecondsSinceEpoch -
          integer(session['pausedAt']);
      session['pausedAt'] = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(persist());
      });
    }
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (foreground && integer(session['rest']) > 0 && remaining == 0) {
        session['rest'] = 0;
        HapticFeedback.mediumImpact();
        persist();
      }
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      syncRest();
    } else {
      persist();
    }
  }

  Future<void> syncRest() async {
    await store.reconcileRest();
    if (mounted && store.draft != null && widget.editing == null) {
      setState(() => session['rest'] = store.draft!['rest']);
      await persist();
    }
  }

  Future<void> persist() async {
    if (widget.editing != null || leaving || saving) return;
    try {
      await store.persistDraft(session);
    } catch (e) {
      if (mounted) message(context, 'Draft could not save: $e');
    }
  }

  void change(VoidCallback action) {
    setState(action);
    persist();
  }

  Future<void> leave() async {
    if (saving || leaving) return;
    if (widget.editing != null) {
      if (!await confirm(
        context,
        'Leave editing?',
        'Unsaved changes to this workout will be discarded.',
        action: 'Leave',
      )) {
        return;
      }
    } else {
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Leave this session?'),
          content: const Text(
            'Save your draft to continue later, or discard it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Keep training'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, 'discard'),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'save'),
              child: const Text('Save & leave'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'save') {
        for (final e in session['entries'] as List) {
          for (final s in e['sets'] as List) {
            if (integer(s['holdStartedAt']) > 0) pauseHold(s);
          }
        }
        session['pausedAt'] = DateTime.now().millisecondsSinceEpoch;
        session['rest'] = 0;
        try {
          await store.persistDraft(session);
        } catch (e) {
          if (mounted) message(context, 'Could not save draft: $e');
          return;
        }
      } else {
        await store.update('draft', null);
      }
      await store.cancelRest();
    }
    if (mounted) {
      setState(() => leaving = true);
      Navigator.pop(context);
    }
  }

  Json exerciseAt(int index) => (session['entries'] as List)[index] as Json;

  void expandExercise(Json entry) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => expandedEntry = entry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = GlobalObjectKey<FormState>(entry).currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: .05,
          duration: const Duration(milliseconds: 220),
        );
      }
    });
  }

  bool validateInputs() {
    for (final entry in session['entries'] as List) {
      final valid = GlobalObjectKey<FormState>(entry).currentState?.validate();
      if (valid == false) {
        expandExercise(entry as Json);
        return false;
      }
    }
    return true;
  }

  Future<void> logAiSet() async {
    if (entries.isEmpty) return;
    final result = await showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * .64,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Section('Log one set from a description'),
              AiAction(
                title: 'Preview set',
                typed: true,
                voice: true,
                queryLabel: 'Describe one set',
                queryHint: 'Bench press 60 kg × 8',

                answer: (text) => workoutAdviceOnline(context, 'set', {
                  'text': text,
                  'choices': aiChoices(entries),
                  'unit': store.unit,
                }),
                result: (value) {
                  final matches = entries
                      .where((e) => e['id'] == value['exerciseId'])
                      .toList();
                  if (matches.length != 1) {
                    return const Text(
                      'Choose an exercise with a unique name in this workout.',
                    );
                  }
                  final e = matches.single, mode = loggingMode(matches.single);
                  final valid = switch (mode) {
                    'Timed' || 'Cardio' => integer(value['seconds']) > 0,
                    'Strength' =>
                      integer(value['reps']) > 0 &&
                          value['load'] is num &&
                          value['unit'] != null,
                    'Assisted' =>
                      integer(value['reps']) > 0 &&
                          value['assistance'] is num &&
                          value['unit'] != null,
                    _ => integer(value['reps']) > 0,
                  };
                  if (!valid) {
                    return const Text(
                      'Some set details are missing. Review your input and try again.',
                    );
                  }
                  double kg(Object? v) =>
                      number(v) / (value['unit'] == 'lb' ? 2.2046226218 : 1);
                  final set = {
                    ...newSet(
                      weight: kg(value['load']),
                      reps: integer(value['reps']),
                    ),
                    'seconds': integer(value['seconds']),
                    'distance': number(value['distanceKm']),
                    'assistance': kg(value['assistance']),
                    'rpe': number(value['rpe']),
                    'complete': true,
                  };
                  try {
                    validateEntries([
                      {
                        ...e,
                        'sets': [set],
                      },
                    ], saved: true);
                  } on FormatException catch (error) {
                    return Text(error.message);
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${e['name']} · ${setDescription(e, set, store.weight)}',
                      ),
                      if (number(set['rpe']) > 0) Text('RPE ${set['rpe']}'),
                      FilledButton(
                        onPressed: () =>
                            Navigator.pop(sheet, {'id': e['id'], 'set': set}),
                        child: const Text('Add completed set'),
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
    if (!mounted || result == null) return;
    final matches = entries.where((e) => e['id'] == result['id']).toList();
    if (matches.length == 1) {
      change(() => (matches.single['sets'] as List).add(result['set']));
      final entry = (session['entries'] as List).cast<Json>().firstWhere(
        (entry) => identical(entry['sets'], matches.single['sets']),
      );
      expandExercise(entry);
    }
  }

  Future<void> addExercise() async {
    final exercise = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => LibraryScreen(store: store, picking: true),
      ),
    );
    if (exercise != null) {
      final entry = store.entry(exercise);
      change(() => (session['entries'] as List).add(entry));
      expandExercise(entry);
    }
  }

  Future<void> startRest([int? seconds]) async {
    final value = seconds ?? integer(store.data['restSeconds'], 90);
    change(
      () => session['rest'] =
          DateTime.now().millisecondsSinceEpoch + value * 1000,
    );
    try {
      await store.scheduleRest(value);
    } catch (e) {
      if (mounted) {
        message(
          context,
          'On-screen timer started; background alert unavailable: $e',
        );
      }
    }
  }

  Future<void> timerOptions() async {
    final value = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Rest between sets'),
        children: [
          for (final seconds in [30, 60, 90, 120, 180, 300])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, seconds),
              child: Text('$seconds seconds'),
            ),
        ],
      ),
    );
    if (value != null) {
      await store.update('restSeconds', value);
      await startRest(value);
    }
  }

  Future<void> finish() async {
    if (!validateInputs()) {
      message(context, 'Check the highlighted inputs.');
      return;
    }
    setState(() => saving = true);
    try {
      Json saved;
      if (widget.editing != null) {
        saved = await store.editWorkout(session);
      } else {
        saved = await store.finish(session);
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(
            widget.editing == null ? 'Session complete!' : 'Workout updated',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.editing == null)
                Text(
                  '+${sessionXp(setCount(saved))} XP',
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: context.trainingAccent,
                  ),
                ),
              Text(
                '${setCount(saved)} sets · ${store.weight(volume(saved))} volume',
              ),
              Text(
                '${integer(saved['duration']) ~/ 60} min · ${number(saved['calories']).round()} estimated kcal',
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (mounted) {
        setState(() => leaving = true);
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        message(context, '$e');
      }
    }
  }

  Future<void> sessionDetails() async {
    final name = TextEditingController(text: '${session['name']}'),
        notes = TextEditingController(text: '${session['notes'] ?? ''}'),
        minutes = TextEditingController(
          text: '${integer(session['duration']) ~/ 60}',
        );
    var date = DateTime.fromMillisecondsSinceEpoch(integer(session['date']));
    final key = GlobalKey<FormState>();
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
                key: key,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Workout details',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: 'Workout name',
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Enter a name' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: notes,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Notes (optional)',
                        hintText: 'How did the session feel?',
                      ),
                    ),
                    if (widget.editing != null) ...[
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: () async {
                          final selected = await showDatePicker(
                            context: c,
                            initialDate: date,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                          );
                          if (selected != null) set(() => date = selected);
                        },
                        icon: const Icon(Icons.calendar_month_outlined),
                        label: Text(dateLabel(date.millisecondsSinceEpoch)),
                      ),
                      TextFormField(
                        controller: minutes,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Duration (minutes)',
                        ),
                        validator: (v) {
                          final n = int.tryParse(v ?? '');
                          return n == null || n < 0 || n > 10000
                              ? 'Enter a valid duration'
                              : null;
                        },
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () {
                          if (!key.currentState!.validate()) return;
                          change(() {
                            session['name'] = name.text.trim();
                            session['notes'] = notes.text;
                            if (widget.editing != null) {
                              session['date'] = date.millisecondsSinceEpoch;
                              session['duration'] =
                                  int.parse(minutes.text) * 60;
                            }
                          });
                          Navigator.pop(c);
                        },
                        child: const Text('Save details'),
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
    name.dispose();
    notes.dispose();
    minutes.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final completed = entries.fold<int>(
      0,
      (sum, e) =>
          sum + rows(e['sets']).where((s) => s['complete'] == true).length,
    );
    final total = entries.fold<double>(
      0,
      (sum, e) =>
          sum +
          rows(e['sets'])
              .where((s) => s['complete'] == true)
              .fold<double>(0, (v, s) => v + setVolume(e, s)),
    );
    return PopScope(
      canPop: leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Save and leave',
            onPressed: leave,
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(
            widget.editing == null ? 'Workout' : 'Edit workout',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              onPressed: saving ? null : finish,
              child: Text(
                saving
                    ? 'Saving…'
                    : widget.editing == null
                    ? 'Finish'
                    : 'Save',
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Workout options',
              itemBuilder: (c) => [
                if (widget.editing == null && entries.isNotEmpty)
                  const PopupMenuItem(
                    value: 'aiSet',
                    child: Text('Log set from text or voice'),
                  ),
                const PopupMenuItem(
                  value: 'details',
                  child: Text('Workout details'),
                ),
                if (widget.editing == null)
                  const PopupMenuItem(
                    value: 'targets',
                    child: Text('Review next-session targets'),
                  ),
              ],
              onSelected: (value) async {
                if (value == 'details') sessionDetails();
                if (value == 'aiSet') await logAiSet();
                if (context.mounted &&
                    value == 'targets' &&
                    await reviewTargets(context, store, session)) {
                  if (mounted) change(() {});
                }
              },
            ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
            buildDefaultDragHandles: false,
            itemCount: entries.length,
            itemBuilder: (_, index) => exerciseCard(index),
            onReorderItem: (from, to) => change(() {
              final list = session['entries'] as List;
              list.insert(to, list.removeAt(from));
            }),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 2, 2, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${session['name']}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Edit workout details',
                            onPressed: sessionDetails,
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: context.subtle,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          _stat(
                            Icons.schedule_outlined,
                            durationLabel(
                              widget.editing == null
                                  ? store.elapsed(session).clamp(0, 8640000)
                                  : integer(session['duration']),
                            ),
                          ),
                          _stat(
                            Icons.check_circle_outline,
                            '$completed ${completed == 1 ? 'set' : 'sets'}',
                            color: context.trainingAccent,
                          ),
                          _stat(Icons.fitness_center, store.weight(total)),
                        ],
                      ),
                    ],
                  ),
                ),
                if (nextExercise != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Next in superset: $nextExercise',
                      style: TextStyle(
                        color: context.insightAccent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (entries.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 56, horizontal: 20),
                    child: Column(
                      children: [
                        Icon(
                          Icons.fitness_center,
                          size: 42,
                          color: context.trainingAccent,
                        ),
                        SizedBox(height: 14),
                        Text(
                          'Ready when you are.',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Add your first exercise to start logging.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.subtle),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            footer: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    side: BorderSide(color: context.colors.outlineVariant),
                  ),
                  onPressed: saving ? null : addExercise,
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('Add exercise'),
                ),
                if (entries.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      'Tap a set number for RPE, set type or removal.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: context.subtle),
                    ),
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: widget.editing != null
            ? null
            : SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: context.colors.surface,
                    border: Border(
                      top: BorderSide(
                        color: context.colors.onSurface.withValues(alpha: .08),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        size: 20,
                        color: context.insightAccent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          onTap: timerOptions,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  remaining > 0 ? 'REST' : 'REST TIMER',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1,
                                    color: context.subtle,
                                  ),
                                ),
                                Text(
                                  remaining > 0
                                      ? durationLabel(remaining)
                                      : '${store.data['restSeconds']}s',
                                  style: TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    color: remaining > 0
                                        ? context.insightAccent
                                        : context.subtle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (remaining > 0) ...[
                        TextButton(
                          onPressed: () {
                            change(() => session['rest'] = 0);
                            store.cancelRest();
                          },
                          child: Text(
                            'Skip',
                            style: TextStyle(color: context.subtle),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () => startRest(remaining + 30),
                          child: const Text('+30s'),
                        ),
                      ] else
                        TextButton(
                          onPressed: timerOptions,
                          child: const Text('Change'),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _stat(IconData icon, String label, {Color? color}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: color ?? context.subtle),
      const SizedBox(width: 5),
      Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color ?? context.subtle,
        ),
      ),
    ],
  );
  Widget exerciseCard(int index) {
    final e = exerciseAt(index);
    return _RetainedExercise(
      key: ObjectKey(e),
      child: Form(
        key: GlobalObjectKey<FormState>(e),
        child: WorkoutExerciseCard(
          entry: e,
          expanded: identical(e, expandedEntry),
          expand: () => expandExercise(e),
          store: store,
          changed: () {
            if (mounted && !leaving) change(() {});
          },
          reorderIndex: !saving ? index : null,
          remove: () => change(() {
            final list = session['entries'] as List;
            list.removeAt(index);
            if (identical(expandedEntry, e)) {
              expandedEntry = list.isEmpty
                  ? null
                  : list[index.clamp(0, list.length - 1)] as Json;
            }
          }),
          complete: (round) {
            if (!validateInputs()) return;
            FocusManager.instance.primaryFocus?.unfocus();
            final row = (e['sets'] as List)[round] as Json;
            final checking = row['complete'] != true;
            row['complete'] = checking;
            try {
              validateEntries([e]);
            } catch (error) {
              row['complete'] = !checking;
              message(context, '$error');
              return;
            }
            change(() {});
            if (checking) {
              HapticFeedback.mediumImpact();
              if (widget.editing == null) {
                final next = nextSupersetEntry(entries, index, round);
                if (next != null) {
                  change(() {
                    nextExercise = '${next['name']}';
                    session['rest'] = 0;
                  });
                  store.cancelRest();
                  final selected = (session['entries'] as List)
                      .cast<Json>()
                      .firstWhere(
                        (entry) => identical(entry['sets'], next['sets']),
                      );
                  expandExercise(selected);
                } else {
                  change(() => nextExercise = null);
                  startRest(
                    integer(
                      e['restSeconds'],
                      integer(store.data['restSeconds'], 90),
                    ),
                  );
                }
              }
              final record = store.stats.records[integer(e['id'])] ?? 0;
              if (loggingMode(e) == 'Strength' &&
                  row['type'] != 'Warm-up' &&
                  record > 0 &&
                  number(row['weight']) > record) {
                message(context, 'New best load!');
              }
            }
          },
        ),
      ),
    );
  }
}

class _RetainedExercise extends StatefulWidget {
  const _RetainedExercise({super.key, required this.child});
  final Widget child;

  @override
  State<_RetainedExercise> createState() => _RetainedExerciseState();
}

class _RetainedExerciseState extends State<_RetainedExercise>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
