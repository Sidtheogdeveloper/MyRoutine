import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'duration_fields.dart';
import 'training_features.dart';

class WorkoutSearchScreen extends StatefulWidget {
  const WorkoutSearchScreen({
    super.key,
    required this.store,
    required this.open,
  });
  final RoutineStore store;
  final Future<void> Function(Json) open;
  @override
  State<WorkoutSearchScreen> createState() => _WorkoutSearchScreenState();
}

class _WorkoutSearchScreenState extends State<WorkoutSearchScreen> {
  String query = '';
  DateTimeRange? range;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Search workouts')),
    body: ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final matches = workoutSearch(
          widget.store.workouts,
          query,
          from: range?.start,
          through: range?.end,
        );
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Exercise, routine, date or notes',
                ),
                onChanged: (s) => setState(() => query = s),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.date_range),
                  label: Text(
                    range == null
                        ? 'Filter dates'
                        : '${dateKey(range!.start)} → ${dateKey(range!.end)}',
                  ),
                  onPressed: () async {
                    final value = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(1970),
                      lastDate: DateTime(2100),
                      initialDateRange: range,
                    );
                    if (value != null && mounted) setState(() => range = value);
                  },
                ),
                if (range != null)
                  TextButton(
                    onPressed: () => setState(() => range = null),
                    child: const Text('Clear dates'),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('${matches.length} matching sessions'),
            ),
            Expanded(
              child: matches.isEmpty
                  ? const Center(child: Text('No workouts match your search.'))
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, i) {
                        final w = matches[i];
                        return ListTile(
                          leading: Icon(
                            w['cardio'] != null
                                ? Icons.directions_run
                                : Icons.fitness_center,
                            color: lime,
                          ),
                          title: Text('${w['name']}'),
                          subtitle: Text(
                            '${dateLabel(integer(w['date']))} · ${integer(w['duration']) ~/ 60} min\n${w['notes'] ?? ''}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            FocusScope.of(context).unfocus();
                            widget.open(w);
                          },
                        );
                      },
                    ),
            ),
          ],
        );
      },
    ),
  );
}

class PersonalBestsPanel extends StatelessWidget {
  const PersonalBestsPanel({
    super.key,
    required this.workouts,
    required this.open,
  });
  final List<Json> workouts;
  final Future<void> Function(Json) open;
  @override
  Widget build(BuildContext context) {
    final records = personalBests(workouts);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Section('Personal bests'),
        const Text(
          'Fastest GPS 5 km, longest ride, plank holds and rep records. Warm-up sets are excluded.',
          style: TextStyle(color: Colors.white60),
        ),
        if (records.isEmpty)
          const Panel(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('Your records will appear as you log sessions.'),
            ),
          ),
        for (final r in records)
          Panel(
            child: ListTile(
              leading: const Icon(Icons.emoji_events_outlined, color: lime),
              title: Text('${r['title']}'),
              subtitle: Text(
                '${dateLabel(integer(r['workout']['date']))} · ${r['workout']['name']}',
              ),
              trailing: Text(
                switch (r['kind']) {
                  'time' => friendlyDuration(integer(r['value']) ~/ 1000),
                  'seconds' => friendlyDuration(integer(r['value'])),
                  'distance' =>
                    '${(number(r['value']) / 1000).toStringAsFixed(2)} km',
                  _ => '${integer(r['value'])} reps',
                },
                style: const TextStyle(
                  color: lime,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onTap: () => open(Map<String, dynamic>.from(r['workout'])),
            ),
          ),
        if (records.any((r) => r['kind'] == 'time'))
          const Text(
            '5 km records use the fastest measured window of a GPS run, excluding manual pauses.',
            style: TextStyle(fontSize: 12, color: Colors.white54),
          ),
      ],
    );
  }
}

class ReminderScreen extends StatefulWidget {
  const ReminderScreen({super.key, required this.store});
  final RoutineStore store;
  @override
  State<ReminderScreen> createState() => _ReminderScreenState();
}

class _ReminderScreenState extends State<ReminderScreen> {
  late List<Json> values;
  bool saving = false;
  String? error;
  @override
  void initState() {
    super.initState();
    final saved = rows(widget.store.data['reminders']);
    values = List.generate(
      7,
      (i) =>
          saved.where((r) => integer(r['day']) == i + 1).firstOrNull ??
          {'day': i + 1, 'hour': 18, 'minute': 0, 'enabled': false},
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Training reminders')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const PageHeading(
          'Make time for you.',
          'Choose your training days and local reminder times.',
        ),
        for (final r in values)
          Panel(
            child: Column(
              children: [
                SwitchListTile(
                  title: Text(
                    const [
                      'Monday',
                      'Tuesday',
                      'Wednesday',
                      'Thursday',
                      'Friday',
                      'Saturday',
                      'Sunday',
                    ][integer(r['day']) - 1],
                  ),
                  subtitle: Text(
                    TimeOfDay(
                      hour: integer(r['hour']),
                      minute: integer(r['minute']),
                    ).format(context),
                  ),
                  value: r['enabled'] == true,
                  onChanged: saving
                      ? null
                      : (value) => setState(() => r['enabled'] = value),
                ),
                TextButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          final time = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay(
                              hour: integer(r['hour']),
                              minute: integer(r['minute']),
                            ),
                          );
                          if (time != null && mounted) {
                            setState(() {
                              r['hour'] = time.hour;
                              r['minute'] = time.minute;
                            });
                          }
                        },
                  icon: const Icon(Icons.schedule),
                  label: const Text('Change time'),
                ),
              ],
            ),
          ),
        if (error != null) Text(error!, style: const TextStyle(color: orange)),
        if (widget.store.reminderWarning != null)
          Text(
            widget.store.reminderWarning!,
            style: const TextStyle(color: orange),
          ),
        FilledButton(
          onPressed: saving
              ? null
              : () async {
                  setState(() {
                    saving = true;
                    error = null;
                  });
                  try {
                    await widget.store.saveReminders(values);
                    if (context.mounted) {
                      message(context, 'Training reminders saved.');
                      Navigator.pop(context);
                    }
                  } catch (e) {
                    if (mounted) setState(() => error = '$e');
                  } finally {
                    if (mounted) setState(() => saving = false);
                  }
                },
          child: Text(saving ? 'Saving…' : 'Save reminders'),
        ),
        TextButton(
          onPressed: Geolocator.openAppSettings,
          child: const Text('Notification settings'),
        ),
        const Text(
          'Reminders repeat weekly in your device’s local time. Android battery-saving settings may delay delivery.',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    ),
  );
}
