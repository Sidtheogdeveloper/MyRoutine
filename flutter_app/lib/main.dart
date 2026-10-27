import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'workout.dart';
import 'planning.dart';
import 'templates.dart';
import 'cardio.dart';
import 'cardio_tracker.dart';
import 'feature_screens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = RoutineStore();
  try {
    await store.load();
    runApp(RoutineApp(store: store));
  } catch (e) {
    runApp(
      MaterialApp(
        theme: routineTheme(),
        home: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'MyRoutine could not open your data. Your stored data has not been erased.\n\n$e',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RoutineApp extends StatelessWidget {
  final RoutineStore store;
  const RoutineApp({super.key, required this.store});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MyRoutine',
    debugShowCheckedModeBanner: false,
    theme: routineTheme(),
    home: ListenableBuilder(
      listenable: store,
      builder: (context, _) =>
          store.profile == null ? Welcome(store: store) : Hub(store: store),
    ),
  );
}

class Welcome extends StatelessWidget {
  final RoutineStore store;
  const Welcome({super.key, required this.store});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.fitness_center, size: 64, color: lime),
              const SizedBox(height: 36),
              const Text(
                'Train. Track.\nLevel up.',
                style: TextStyle(fontSize: 48, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 20),
              const Text(
                'Your training, your pace. Plan your week, log every set, and see how far you have come.\n\nWorks offline. No account needed.',
                style: TextStyle(fontSize: 17, color: Colors.white70),
              ),
              const SizedBox(height: 32),
              FilledButton.icon(
                onPressed: () => editProfile(context, store),
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Create your athlete profile'),
              ),
              if (store.migrationWarning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Text(store.migrationWarning!),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> editProfile(BuildContext context, RoutineStore store) async {
  final p = store.profile ?? {};
  final name = TextEditingController(text: p['name'] ?? '');
  final age = TextEditingController(text: '${p['age'] ?? ''}');
  final height = TextEditingController(text: '${p['heightCm'] ?? ''}');
  final weight = TextEditingController(
    text: p['weightKg'] == null
        ? ''
        : store.displayWeight(number(p['weightKg'])).toStringAsFixed(1),
  );
  final fat = TextEditingController(
    text: number(p['bodyFatPercentage'], -1) < 0
        ? ''
        : '${p['bodyFatPercentage']}',
  );
  var gender = '${p['gender'] ?? 'Prefer not to say'}';
  final key = GlobalKey<FormState>();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Athlete profile'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Form(
              key: key,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Name'),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Enter your name'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  for (final field in [
                    (age, 'Age', 1.0, 120.0),
                    (height, 'Height (cm)', 30.0, 300.0),
                    (
                      weight,
                      'Bodyweight (${store.unit})',
                      1.0,
                      store.displayWeight(500),
                    ),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        controller: field.$1,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(labelText: field.$2),
                        validator: (v) {
                          final n = double.tryParse(v ?? '');
                          return n == null ||
                                  !n.isFinite ||
                                  n < field.$3 ||
                                  n > field.$4 ||
                                  (field.$1 == age && n != n.roundToDouble())
                              ? 'Enter a valid ${field.$2.toLowerCase()}'
                              : null;
                        },
                      ),
                    ),
                  DropdownButtonFormField<String>(
                    initialValue: gender,
                    decoration: const InputDecoration(labelText: 'Gender'),
                    items: ['Male', 'Female', 'Other', 'Prefer not to say']
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) => set(() => gender = v!),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: fat,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Body fat % (optional)',
                    ),
                    validator: (v) {
                      if (v == null || v.isEmpty) return null;
                      final n = double.tryParse(v);
                      return n == null || !n.isFinite || n <= 0 || n > 75
                          ? 'Enter a percentage between 0 and 75'
                          : null;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (store.profile != null)
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
          FilledButton(
            onPressed: () async {
              if (!key.currentState!.validate()) return;
              try {
                await store.update('profile', {
                  'name': name.text.trim(),
                  'age': int.parse(age.text),
                  'gender': gender,
                  'heightCm': double.parse(height.text),
                  'weightKg': store.storedWeight(double.parse(weight.text)),
                  'bodyFatPercentage': fat.text.isEmpty
                      ? -1
                      : double.parse(fat.text),
                });
                if (c.mounted) Navigator.pop(c);
              } catch (e) {
                if (c.mounted) message(c, 'Could not save profile: $e');
              }
            },
            child: const Text('Save profile'),
          ),
        ],
      ),
    ),
  );
  for (final controller in [name, age, height, weight, fat]) {
    controller.dispose();
  }
}

class Hub extends StatefulWidget {
  final RoutineStore store;
  const Hub({super.key, required this.store});
  @override
  State<Hub> createState() => _HubState();
}

class _HubState extends State<Hub> {
  int tab = 0;
  RoutineStore get s => widget.store;
  late final CardioTracker cardio;
  @override
  void initState() {
    super.initState();
    cardio = CardioTracker(s);
  }

  @override
  void dispose() {
    cardio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text(
        'MYROUTINE',
        style: TextStyle(
          letterSpacing: 3,
          fontSize: 15,
          fontWeight: FontWeight.w900,
        ),
      ),
      actions: [
        IconButton(
          tooltip: 'Search workouts',
          icon: const Icon(Icons.search),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => WorkoutSearchScreen(store: s, open: details),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Calendar',
          icon: const Icon(Icons.calendar_month_outlined),
          onPressed: calendar,
        ),
      ],
    ),
    body: tab == 2
        ? CardioPage(tracker: cardio)
        : ListenableBuilder(
            listenable: s,
            builder: (c, _) => ListView(
              key: PageStorageKey(tab),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              children: switch (tab) {
                0 => home(),
                1 => train(),
                3 => progress(),
                4 => quests(),
                _ => athlete(),
              },
            ),
          ),
    bottomNavigationBar: NavigationBar(
      labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
      selectedIndex: tab,
      onDestinationSelected: (v) => setState(() => tab = v),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home),
          label: 'Home',
        ),
        NavigationDestination(icon: Icon(Icons.fitness_center), label: 'Train'),
        NavigationDestination(
          icon: Icon(Icons.directions_run),
          label: 'Cardio',
        ),
        NavigationDestination(icon: Icon(Icons.insights), label: 'Progress'),
        NavigationDestination(
          icon: Icon(Icons.emoji_events_outlined),
          label: 'Quests',
        ),
        NavigationDestination(icon: Icon(Icons.person_outline), label: 'You'),
      ],
    ),
  );
  Widget metric(String label, String value, Color color) => Expanded(
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          Text(
            label,
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ],
      ),
    ),
  );
  Future<void> launch(
    String name,
    List<Json> entries, {
    bool resume = false,
  }) async {
    if (!resume &&
        s.draft != null &&
        !await confirm(
          context,
          'Replace unfinished session?',
          'Your saved draft will be replaced by this workout.',
          action: 'Replace',
        )) {
      return;
    }
    if (!resume) await s.start(name, entries);
    if (resume) await s.reconcileRest();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WorkoutScreen(store: s)),
    );
    if (mounted) setState(() {});
  }

  List<Widget> home() {
    final stats = s.stats,
        today = DateTime.now(),
        routine = s.routine(DateTime.now().weekday);
    final water = integer((s.data['water'] as Map)[dateKey(today)]);
    return [
      PageHeading(
        'Hey, ${s.profile?['name']}.',
        '${dateLabel(today.millisecondsSinceEpoch)} · ${stats.rank}',
      ),
      if (cardio.hasSession)
        Panel(
          child: ListTile(
            leading: const Icon(Icons.directions_run, color: lime),
            title: Text(
              cardio.running ? 'Cardio recording' : 'Cardio session paused',
            ),
            subtitle: const Text('Open Cardio to view your route or finish.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(() => tab = 2),
          ),
        ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${stats.week.length} / ${s.data['goal']} sessions this week',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(7, (i) {
                final day = weekStart(today).add(Duration(days: i));
                final trained = stats.week.any(
                  (w) =>
                      dateKey(
                        DateTime.fromMillisecondsSinceEpoch(integer(w['date'])),
                      ) ==
                      dateKey(day),
                );
                return Column(
                  children: [
                    Text(['M', 'T', 'W', 'T', 'F', 'S', 'S'][i]),
                    const SizedBox(height: 8),
                    CircleAvatar(
                      radius: 17,
                      backgroundColor: trained
                          ? lime
                          : day.day == today.day
                          ? purple
                          : background,
                      child: trained
                          ? const Icon(
                              Icons.check,
                              size: 18,
                              color: Colors.black,
                            )
                          : Text(
                              '${day.day}',
                              style: const TextStyle(color: Colors.white),
                            ),
                    ),
                  ],
                );
              }),
            ),
          ],
        ),
      ),
      if (s.draft != null)
        Panel(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_circle, color: lime),
            title: const Text('Resume your session'),
            subtitle: Text('${s.draft!['name']}'),
            onTap: () => launch('', [], resume: true),
          ),
        ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              routine?['rest'] == true
                  ? 'Recovery day'
                  : routine?['name'] ?? 'Make today count.',
              style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Text(
              routine?['rest'] == true
                  ? 'Rest is part of your training. Your next session will be here.'
                  : routine == null
                  ? 'Start fresh or choose a routine in Train.'
                  : '${rows(routine['entries']).length} exercises planned',
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: Text(
                routine == null || routine['rest'] == true
                    ? 'Start freestyle'
                    : 'Start today’s workout',
              ),
              onPressed: () => launch(
                routine?['rest'] == false
                    ? '${routine!['name']}'
                    : 'Freestyle session',
                routine?['rest'] == false
                    ? prepare(rows(routine!['entries']))
                    : [],
              ),
            ),
          ],
        ),
      ),
      Row(
        children: [
          metric('Completed sets this week', '${stats.weeklySets}', lime),
          const SizedBox(width: 12),
          metric('Volume this week', s.weight(stats.weeklyVolume), purple),
        ],
      ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Level ${stats.level} · ${stats.rank}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: stats.xp % 500 / 500, color: lime),
            const SizedBox(height: 10),
            Text('${stats.xp % 500} / 500 XP · ${stats.streak} active weeks'),
          ],
        ),
      ),
      Section(
        'Recent sessions',
        action: TextButton(
          onPressed: () => setState(() => tab = 2),
          child: const Text('See all'),
        ),
      ),
      ...history(s.workouts.take(3).toList()),
      const Section('Daily check-in'),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hydration',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            Text('$water glasses · ${water * 250} ml today'),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: (water / 8).clamp(0, 1),
              color: purple,
            ),
            Row(
              children: [
                IconButton(
                  tooltip: 'Remove a glass',
                  onPressed: water == 0
                      ? null
                      : () {
                          (s.data['water'] as Map)[dateKey(today)] = water - 1;
                          s.save();
                        },
                  icon: const Icon(Icons.remove),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    (s.data['water'] as Map)[dateKey(today)] = water + 1;
                    s.save();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Log 250 ml'),
                ),
              ],
            ),
            const Text(
              'A tracking aid; your fluid needs may vary.',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ),
      ),
    ];
  }

  List<Json> prepare(List<Json> entries) => entries.map((e) {
    final planned = s.entry(
      e,
      sets: rows(e['sets']).length,
      reps: rows(e['sets']).isEmpty
          ? 8
          : integer(rows(e['sets']).first['reps']),
    );
    final original = rows(e['sets']);
    for (var i = 0; i < original.length; i++) {
      (planned['sets'] as List)[i]['reps'] = original[i]['reps'];
    }
    planned.addAll({
      for (final key in [
        'mode',
        'superset',
        'restSeconds',
        'repMin',
        'repMax',
        'increment',
      ])
        if (e.containsKey(key)) key: e[key],
    });
    for (var i = 0; i < original.length; i++) {
      for (final key in ['seconds', 'distance', 'assistance', 'type']) {
        if (original[i].containsKey(key)) {
          (planned['sets'] as List)[i][key] = original[i][key];
        }
      }
    }
    return planned;
  }).toList();
  List<Widget> train() => [
    const PageHeading(
      'Train with intent.',
      'Build your week. Put the work in.',
    ),
    FilledButton.icon(
      onPressed: () => launch('Freestyle session', []),
      icon: const Icon(Icons.add),
      label: const Text('Start freestyle workout'),
    ),
    const Section('Quick starts'),
    Wrap(
      spacing: 10,
      runSpacing: 10,
      children: ['Push', 'Pull', 'Legs', 'Full body']
          .map(
            (name) => ActionChip(
              label: Text(name),
              onPressed: () {
                final names = presetNames(name);
                final entries = names
                    .map(
                      (n) => s.catalog
                          .where(
                            (e) =>
                                '${e['name']}'.toLowerCase() == n.toLowerCase(),
                          )
                          .firstOrNull,
                    )
                    .whereType<Json>()
                    .map(s.entry)
                    .toList();
                launch('$name session', entries);
              },
            ),
          )
          .toList(),
    ),
    Section(
      'Your weekly split',
      action: IconButton(
        tooltip: 'Plate calculator',
        onPressed: () => plates(context, s),
        icon: const Icon(Icons.calculate_outlined),
      ),
    ),
    ...List.generate(7, (i) {
      final r = s.routine(i + 1);
      return Panel(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${days[i]} · ${r?['name'] ?? 'Not planned'}'),
          subtitle: Text(
            r?['rest'] == true
                ? 'Rest day'
                : '${rows(r?['entries']).length} exercises',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RoutineEditor(store: s, day: i + 1),
            ),
          ),
        ),
      );
    }),
    const Section('Exercise library'),
    OutlinedButton.icon(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TemplatesScreen(store: s)),
      ),
      icon: const Icon(Icons.bookmarks_outlined),
      label: const Text('Reusable workout templates'),
    ),
    OutlinedButton.icon(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => LibraryScreen(store: s)),
      ),
      icon: const Icon(Icons.search),
      label: Text('Browse ${s.catalog.length} exercises'),
    ),
  ];
  List<Widget> progress() {
    final stats = s.stats;
    final records = stats.records.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final muscles = stats.muscles(workingOnly: true);
    return [
      const PageHeading(
        'Your work adds up.',
        'Every session is a step forward.',
      ),
      Row(
        children: [
          metric('Recorded sessions', '${stats.valid.length}', lime),
          const SizedBox(width: 12),
          metric('Lifetime volume', s.weight(stats.totalVolume), purple),
        ],
      ),
      const Section('Volume trend'),
      TrendChart(workouts: s.workouts, store: s),
      const Section('Training consistency'),
      TrendChart(workouts: s.workouts, store: s, metric: 'consistency'),
      const Section('Exercise progress'),
      OutlinedButton(
        onPressed: () async {
          final e = await Navigator.push<Json>(
            context,
            MaterialPageRoute(
              builder: (_) => LibraryScreen(store: s, picking: true),
            ),
          );
          if (e != null) await exerciseHistory(integer(e['id']));
        },
        child: const Text('View any exercise history'),
      ),
      PersonalBestsPanel(workouts: s.workouts, open: details),
      const Section('Best weighted loads'),
      if (records.isEmpty)
        const Panel(
          child: Text('Log weighted sets to start your record book.'),
        ),
      ...records.map(
        (r) => Panel(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${s.catalog.firstWhere((e) => integer(e['id']) == r.key, orElse: () => s.exercise(r.key))['name']}',
            ),
            subtitle: Text('Best load · ${s.weight(r.value)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => exerciseHistory(r.key),
          ),
        ),
      ),
      const Section('Working sets by muscle · this week'),
      if (muscles.isEmpty)
        const Panel(
          child: Text('Complete working sets to see your muscle distribution.'),
        ),
      ...muscles.entries.map(
        (e) => Panel(
          child: Row(
            children: [
              Expanded(child: Text(e.key)),
              Text('${e.value} sets', style: const TextStyle(color: purple)),
            ],
          ),
        ),
      ),
      Section(
        'Workout journal',
        action: TextButton(onPressed: calendar, child: const Text('Calendar')),
      ),
      ...history(s.workouts),
    ];
  }

  List<Widget> history(List<Json> workouts) => workouts.isEmpty
      ? [
          const Panel(
            child: Text(
              'Day one starts here. Your completed workouts will appear here.',
            ),
          ),
        ]
      : workouts
            .map(
              (w) => Panel(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${w['name']}'),
                  subtitle: Text(
                    w['cardio'] != null
                        ? '${dateLabel(integer(w['date']))}\n${(number(w['cardio']['distanceMeters']) / 1000).toStringAsFixed(2)} km · ${integer(w['duration']) ~/ 60} min · GPS'
                        : '${dateLabel(integer(w['date']))}\n${setCount(w)} sets · ${integer(w['duration']) ~/ 60} min · ${s.weight(volume(w))} volume',
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => details(w),
                ),
              ),
            )
            .toList();
  Future<void> details(Json w) async {
    if (w['cardio'] != null) {
      await showCardioDetails(context, s, w);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * .85,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            PageHeading(
              '${w['name']}',
              '${dateLabel(integer(w['date']))} · ${integer(w['duration']) ~/ 60} min · ${number(w['calories']).round()} estimated kcal',
            ),
            if ('${w['notes'] ?? ''}'.isNotEmpty) Text('${w['notes']}'),
            ...rows(w['entries']).map(
              (e) => Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${e['name']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    ...rows(e['sets']).map(
                      (r) => Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          '${r['type']} · ${setDescription(e, r, s.weight)}${number(r['rpe']) > 0 ? ' · RPE ${r['rpe']}' : ''}',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                launch(
                  '${w['name']}',
                  rows(w['entries'])
                      .map(
                        (e) => {
                          ...copyJson(e),
                          'sets': rows(e['sets'])
                              .map(
                                (r) => {
                                  ...r,
                                  'complete': false,
                                  'holdStartedAt': 0,
                                  'holdElapsedMillis': 0,
                                },
                              )
                              .toList(),
                        },
                      )
                      .toList(),
                );
              },
              child: const Text('Repeat session'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => WorkoutScreen(store: s, editing: w),
                  ),
                );
              },
              child: const Text('Edit saved workout'),
            ),
            OutlinedButton(
              onPressed: () => SharePlus.instance.share(
                ShareParams(
                  text: shareText(w),
                  sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
                ),
              ),
              child: const Text('Share session'),
            ),
            TextButton(
              onPressed: () async {
                if (!await confirm(
                  c,
                  'Delete session?',
                  'Its sets and workout XP will be removed.',
                  action: 'Delete',
                )) {
                  return;
                }
                await s.deleteWorkout(w);
                if (!c.mounted || !mounted) return;
                Navigator.pop(c);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text('Session deleted'),
                    action: SnackBarAction(
                      label: 'Undo',
                      onPressed: () {
                        s.undoDelete(w);
                      },
                    ),
                  ),
                );
              },
              child: const Text(
                'Delete session',
                style: TextStyle(color: orange),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String shareText(Json w) =>
      'MyRoutine · ${w['name']}\n${dateLabel(integer(w['date']))}\n${setCount(w)} sets · ${s.weight(volume(w))} volume\n${rows(w['entries']).map((e) => '${e['name']}: ${rows(e['sets']).map((r) => setDescription(e, r, s.weight)).join(', ')}').join('\n')}';
  Future<void> exerciseHistory(int id) async {
    final e = s.catalog.firstWhere(
      (e) => integer(e['id']) == id,
      orElse: () => s.exercise(id),
    );
    final matches = s.workouts
        .where((w) => rows(w['entries']).any((e) => integer(e['id']) == id))
        .toList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * .8,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            PageHeading(
              '${e['name']}',
              'Your recorded performance across sessions',
            ),
            TrendChart(workouts: matches, store: s, exerciseId: id),
            ...matches.map((w) {
              final entry = rows(w['entries'])
                  .firstWhere((e) => integer(e['id']) == id);
              final sets = rows(entry['sets']);
              final best = sets.fold<double>(
                0,
                (v, r) => e1rm(number(r['weight']), integer(r['reps'])) > v
                    ? e1rm(number(r['weight']), integer(r['reps']))
                    : v,
              );
              return Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dateLabel(integer(w['date']))),
                    if (loggingMode(entry) == 'Strength')
                      Text(
                        '${s.weight(best)} estimated 1RM',
                        style: const TextStyle(color: lime),
                      ),
                    ...sets.map(
                      (r) => Text(setDescription(entry, r, s.weight)),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Future<void> calendar() async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (date == null || !mounted) return;
    final matches = s.workouts
        .where(
          (w) =>
              dateKey(
                DateTime.fromMillisecondsSinceEpoch(integer(w['date'])),
              ) ==
              dateKey(date),
        )
        .toList();
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (c) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          PageHeading(
            dateLabel(date.millisecondsSinceEpoch),
            '${matches.length} sessions',
          ),
          ...history(matches),
        ],
      ),
    );
  }

  List<Widget> quests() {
    final stats = s.stats;
    final definitions = [
      (
        'showup',
        'Show up for yourself',
        stats.week.length,
        integer(s.data['goal']),
        150,
      ),
      ('sets', 'Rep by rep', stats.weeklySets, 40, 100),
      ('volume', 'Move a mountain', stats.weeklyVolume.toInt(), 10000, 100),
    ];
    final trophies = [
      ('first', 'First rep', 'Save your first workout'),
      ('ten', 'Finding your rhythm', 'Complete 10 workouts'),
      ('fifty', 'Iron regular', 'Complete 50 workouts'),
      ('hundred', 'Century club', 'Log 100 completed sets'),
      ('volume', 'Heavy hitter', 'Lift 10,000 kg in total'),
      ('streak', 'Built on consistency', 'Train in 4 consecutive weeks'),
    ];
    return [
      PageHeading(stats.rank, 'Level ${stats.level} · ${stats.xp} lifetime XP'),
      LinearProgressIndicator(value: stats.xp % 500 / 500, color: lime),
      const Section('Weekly quests'),
      const Text('Reset each Monday. Rest days are part of the game.'),
      ...definitions.map((q) {
        final id =
                'claim_${weekStart(DateTime.now()).millisecondsSinceEpoch}_${q.$1}',
            claimed = (s.data['claims'] as List).contains(id);
        return Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                q.$2,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text('${q.$3} / ${q.$4} · +${q.$5} XP'),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: (q.$3 / q.$4).clamp(0, 1),
                color: purple,
              ),
              if (claimed)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'Reward collected ✓',
                    style: TextStyle(color: lime),
                  ),
                ),
              if (!claimed && q.$3 >= q.$4)
                TextButton(
                  onPressed: () {
                    (s.data['claims'] as List).add(id);
                    s.data['questXp'] = integer(s.data['questXp']) + q.$5;
                    s.save();
                  },
                  child: const Text('Claim reward'),
                ),
            ],
          ),
        );
      }),
      const Section('Trophy cabinet'),
      ...trophies.map((t) {
        final unlocked = (s.data['unlocks'] as Map)[t.$1];
        return Panel(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              unlocked == null ? Icons.lock_outline : Icons.emoji_events,
              color: unlocked == null ? Colors.white38 : orange,
            ),
            title: Text(t.$2),
            subtitle: Text(
              unlocked == null
                  ? t.$3
                  : 'Earned ${dateLabel(integer(unlocked))}',
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> athlete() => [
    PageHeading('${s.profile?['name']}', 'Your athlete space.'),
    const Section('Preferences'),
    Panel(
      child: ListTile(
        leading: const Icon(Icons.notifications_outlined),
        title: const Text('Training reminders'),
        subtitle: const Text('Choose days and times for your workouts'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ReminderScreen(store: s)),
        ),
      ),
    ),
    Panel(
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Physical profile'),
            subtitle: Text(
              '${s.weight(number(s.profile?['weightKg']))} · ${s.profile?['heightCm']} cm',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => editProfile(context, s),
          ),
          DropdownButtonFormField<int>(
            initialValue: integer(s.data['goal']),
            decoration: const InputDecoration(labelText: 'Weekly session goal'),
            items: List.generate(
              5,
              (i) => DropdownMenuItem(
                value: i + 2,
                child: Text('${i + 2} sessions'),
              ),
            ),
            onChanged: (v) => s.update('goal', v),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'kg', label: Text('Kilograms')),
              ButtonSegment(value: 'lb', label: Text('Pounds')),
            ],
            selected: {s.unit},
            onSelectionChanged: (v) => s.update('unit', v.first),
          ),
          if (Platform.isAndroid)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('Allow precise rest alerts'),
              subtitle: const Text(
                'Android can delay background timers without this access.',
              ),
              onTap: () async {
                try {
                  await RoutineStore.channel.invokeMethod('requestPreciseRest');
                } catch (error) {
                  if (mounted) {
                    message(
                      context,
                      'Could not open rest-alert settings: $error',
                    );
                  }
                }
              },
            ),
        ],
      ),
    ),
    Section(
      'Bodyweight journal',
      action: IconButton(
        tooltip: 'Log bodyweight',
        onPressed: logWeight,
        icon: const Icon(Icons.add),
      ),
    ),
    TrendChart(workouts: s.workouts, store: s, metric: 'bodyweight'),
    ...rows(s.data['bodyweights']).reversed.map(
      (w) => Panel(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.weight(number(w['kg']))),
          subtitle: Text('${w['label'] ?? dateLabel(integer(w['date']))}'),
          trailing: IconButton(
            tooltip: 'Delete check-in',
            onPressed: () async {
              if (await confirm(
                context,
                'Delete check-in?',
                'Remove this bodyweight entry?',
                action: 'Delete',
              )) {
                (s.data['bodyweights'] as List).removeWhere(
                  (e) => e['date'] == w['date'] && e['kg'] == w['kg'],
                );
                await s.save();
              }
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      ),
    ),
    const Section('Your data'),
    Panel(
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.file_download_outlined),
            title: const Text('Export workout CSV'),
            onTap: () => exportFile('MyRoutine-workouts.csv', s.csv()),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.backup_outlined),
            title: const Text('Save complete backup'),
            subtitle: const Text(
              'Workouts, routines, profile, rewards and draft',
            ),
            onTap: () => exportFile('MyRoutine-backup.json', s.backup()),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.restore),
            title: const Text('Restore backup'),
            onTap: restore,
          ),
        ],
      ),
    ),
    const Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        'Stored on this device. Calorie and 1RM values are estimates. Back up before changing devices.',
        style: TextStyle(color: Colors.white54),
      ),
    ),
  ];
  Future<void> exportFile(String name, String contents) async {
    try {
      final result = await FilePicker.saveFile(
        dialogTitle: 'Save $name',
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode(contents)),
      );
      if (result != null && mounted) message(context, 'Saved $name');
    } catch (e) {
      if (mounted) message(context, 'Could not export: $e');
    }
  }

  Future<void> restore() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null || !mounted) return;
      if (!await confirm(
        context,
        'Replace data with backup?',
        'Your current Flutter data will be replaced. Save a backup first.',
        action: 'Restore',
      )) {
        return;
      }
      await s.restore(utf8.decode(await file.readAsBytes()));
      if (mounted) message(context, 'Backup restored');
    } catch (e) {
      if (mounted) message(context, 'Could not restore: $e');
    }
  }

  Future<void> logWeight() async {
    final controller = TextEditingController();
    var sync = true;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Bodyweight check-in'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: 'Weight (${s.unit})'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use for profile weight'),
                value: sync,
                onChanged: (v) => set(() => sync = v!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final value = double.tryParse(controller.text),
                    kg = s.storedWeight(value ?? 0);
                if (value == null || !kg.isFinite || kg <= 0 || kg > 500) {
                  message(c, 'Enter a valid bodyweight');
                  return;
                }
                (s.data['bodyweights'] as List).add({
                  'date': DateTime.now().millisecondsSinceEpoch,
                  'kg': kg,
                });
                if (sync) (s.data['profile'] as Map)['weightKg'] = kg;
                await s.save();
                if (c.mounted) Navigator.pop(c);
              },
              child: const Text('Log weight'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
  }
}
