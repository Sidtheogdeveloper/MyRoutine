import 'package:flutter/material.dart';

import 'cardio_data.dart';
import 'community_api.dart';
import 'models.dart';
import 'store.dart';

List<Json> workoutResultOptions(RoutineStore store, Json workout) {
  final earlier = store.workouts.where(
    (other) => integer(other['date']) < integer(workout['date']),
  );
  final records = TrainingStats(earlier.toList()).records;
  final options = <Json>[];
  for (final entry in rows(workout['entries'])) {
    final sets = rows(entry['sets']).where((set) => set['complete'] == true);
    if (sets.isEmpty) continue;
    final name = (entry['name'] as String? ?? '').trim();
    if (name.isEmpty) continue;
    final label = String.fromCharCodes(name.runes.take(100));
    options.add({
      'kind': 'exercise',
      'label': label,
      'value': '${sets.length} completed ${sets.length == 1 ? 'set' : 'sets'}',
    });
    if (loggingMode(entry) != 'Strength') continue;
    final best = sets
        .where((set) => set['type'] != 'Warm-up')
        .fold<double>(
          0,
          (weight, set) =>
              number(set['weight']) > weight ? number(set['weight']) : weight,
        );
    if (best > (records[integer(entry['id'])] ?? 0)) {
      options.add({
        'kind': 'record',
        'label': label,
        'value': store.weight(best),
      });
    }
  }
  if (workout['cardio'] case final Json cardio) {
    final meters = number(cardio['distanceMeters']);
    final millis = integer(cardio['movingMillis'] ?? cardio['elapsedMillis']);
    if (meters >= 20 && millis > 0) {
      final cycling = cardio['activity'] == 'Cycling';
      options.add({
        'kind': 'pace',
        'label': cycling ? 'Average speed' : 'Average moving pace',
        'value': cycling
            ? '${(meters * 3600 / millis).toStringAsFixed(1)} km/h'
            : '${cardioPace(meters, millis)} /km',
      });
    }
  }
  return options;
}

Future<bool> shareWorkoutResult(
  BuildContext context, {
  required CommunityAction action,
  required RoutineStore store,
  required bool privateProfile,
  Json? workout,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _ResultComposer(
        action: action,
        store: store,
        privateProfile: privateProfile,
        workout: workout,
      ),
    ) ??
    false;

class _ResultComposer extends StatefulWidget {
  const _ResultComposer({
    required this.action,
    required this.store,
    required this.privateProfile,
    this.workout,
  });

  final CommunityAction action;
  final RoutineStore store;
  final bool privateProfile;
  final Json? workout;

  @override
  State<_ResultComposer> createState() => _ResultComposerState();
}

class _ResultComposerState extends State<_ResultComposer> {
  final _title = TextEditingController();
  final _caption = TextEditingController();
  final _selected = <int>{};
  late final _workouts = widget.store.workouts.take(50).toList();
  List<Json> _options = [];
  int? _workout;
  String _audience = 'followers';
  String? _error;
  bool _posting = false;

  @override
  void initState() {
    super.initState();
    if (widget.workout case final Json workout) _chooseWorkout(workout);
  }

  void _chooseWorkout(Json workout) {
    _title.text = String.fromCharCodes(
      (workout['name'] as String? ?? 'Workout').runes.take(120),
    );
    _selected.clear();
    _options = workoutResultOptions(widget.store, workout);
  }

  Future<void> _publish() async {
    setState(() {
      _posting = true;
      _error = null;
    });
    try {
      await widget.action('result_publish', {
        'audience': _audience,
        'caption': _caption.text.trim(),
        'card': {
          'title': _title.text.trim(),
          'items': [
            for (var index = 0; index < _options.length; index++)
              if (_selected.contains(index)) _options[index],
          ],
        },
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _posting = false;
          _error = error is StateError
              ? error.message
              : 'Could not post this workout. Try again.';
        });
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_posting,
    child: AlertDialog(
      scrollable: true,
      title: const Text('Share workout results'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.workout == null)
            DropdownButtonFormField<int>(
              decoration: const InputDecoration(labelText: 'Saved workout'),
              initialValue: _workout,
              isExpanded: true,
              items: [
                for (var i = 0; i < _workouts.length; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(
                      '${_workouts[i]['name']} · ${dateLabel(integer(_workouts[i]['date']))}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _posting || _workouts.isEmpty
                  ? null
                  : (index) => setState(() {
                      _workout = index;
                      _chooseWorkout(_workouts[index!]);
                    }),
            ),
          if (_workout != null || widget.workout != null) ...[
            TextField(
              controller: _title,
              enabled: !_posting,
              decoration: const InputDecoration(labelText: 'Card title'),
              maxLength: 120,
              onChanged: (_) => setState(() {}),
            ),
            const Text(
              'Pick up to 12 results to share. Notes and routes stay private.',
            ),
            if (_options.isEmpty)
              const Text('This workout has no completed results to share.'),
            for (var i = 0; i < _options.length; i++)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${_options[i]['label']}'),
                subtitle: Text(
                  '${_options[i]['kind'] == 'record' ? 'PR · ' : ''}${_options[i]['value']}',
                ),
                value: _selected.contains(i),
                onChanged:
                    _posting ||
                        (_selected.length >= 12 && !_selected.contains(i))
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          _selected.add(i);
                        } else {
                          _selected.remove(i);
                        }
                      }),
              ),
            TextField(
              controller: _caption,
              enabled: !_posting,
              maxLength: 1500,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Caption (optional)',
              ),
            ),
            if (!widget.privateProfile)
              DropdownButtonFormField<String>(
                initialValue: _audience,
                decoration: const InputDecoration(labelText: 'Audience'),
                items: const [
                  DropdownMenuItem(
                    value: 'followers',
                    child: Text('Followers'),
                  ),
                  DropdownMenuItem(value: 'public', child: Text('Public')),
                ],
                onChanged: _posting
                    ? null
                    : (value) => setState(() => _audience = value!),
              ),
          ],
          if (_error case final String error) Text(error),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _posting ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _posting || _title.text.trim().isEmpty || _selected.isEmpty
              ? null
              : _publish,
          child: Text(_posting ? 'Posting…' : 'Post workout'),
        ),
      ],
    ),
  );
}

class WorkoutResultCard extends StatelessWidget {
  const WorkoutResultCard({super.key, required this.card});

  final Json card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: theme.colorScheme.primaryContainer,
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${card['title']}',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            for (final item in rows(card['items']))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      switch (item['kind']) {
                        'record' => Icons.emoji_events_outlined,
                        'pace' => Icons.speed,
                        _ => Icons.fitness_center,
                      },
                      size: 16,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${item['label']}')),
                    Flexible(
                      child: Text(
                        '${item['kind'] == 'record' ? 'PR · ' : ''}${item['value']}',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
