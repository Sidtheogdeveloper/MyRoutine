import 'package:flutter/material.dart';

import 'charts.dart';
import 'duration_fields.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'training_features.dart';

class ProgressDashboard extends StatefulWidget {
  const ProgressDashboard({
    super.key,
    required this.store,
    required this.openWorkout,
    required this.openExercise,
    required this.pickExercise,
    required this.openJournal,
  });

  final RoutineStore store;
  final Future<void> Function(Json) openWorkout;
  final Future<void> Function(int) openExercise;
  final VoidCallback pickExercise, openJournal;

  @override
  State<ProgressDashboard> createState() => _ProgressDashboardState();
}

enum _Trend {
  volume('Volume', 'volume'),
  sessions('Consistency', 'consistency'),
  bodyweight('Bodyweight', 'bodyweight');

  const _Trend(this.label, this.metric);
  final String label, metric;
}

class _ProgressDashboardState extends State<ProgressDashboard>
    with AutomaticKeepAliveClientMixin {
  _Trend _trend = _Trend.volume;

  @override
  bool get wantKeepAlive => true;

  void _openPage(String title, Widget child) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          builder: (_) => _ProgressPage(title: title, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final workouts = widget.store.workouts;
    final stats = TrainingStats(workouts);
    return ListView(
      key: const PageStorageKey('progress'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 30),
      children: [
        _WeekSummary(stats: stats),
        const SizedBox(height: 12),
        _ProgressShortcuts(
          actions: [
            (
              label: 'Records',
              icon: Icons.emoji_events_outlined,
              open: () => _openPage(
                'Personal records',
                _Records(
                  store: widget.store,
                  openWorkout: widget.openWorkout,
                  openExercise: widget.openExercise,
                  pickExercise: widget.pickExercise,
                ),
              ),
            ),
            (
              label: 'Breakdown',
              icon: Icons.bar_chart_rounded,
              open: () => _openPage(
                'Training breakdown',
                _TrainingBreakdown(store: widget.store),
              ),
            ),
            (
              label: 'Journal',
              icon: Icons.history_rounded,
              open: widget.openJournal,
            ),
          ],
        ),
        const Section('Trends'),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final trend in _Trend.values)
                    ChoiceChip(
                      label: Text(trend.label),
                      selected: trend == _trend,
                      showCheckmark: false,
                      selectedColor: context.colors.primaryContainer,
                      onSelected: (_) => setState(() => _trend = trend),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TrendChart(
                workouts: workouts,
                store: widget.store,
                metric: _trend.metric,
                embedded: true,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProgressShortcuts extends StatelessWidget {
  const _ProgressShortcuts({required this.actions});

  final List<({String label, IconData icon, VoidCallback open})> actions;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final labelScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final horizontal =
            constraints.maxWidth >= 96 * actions.length * labelScale;
        final buttons = [
          for (final action in actions)
            TextButton(
              onPressed: action.open,
              style: TextButton.styleFrom(
                foregroundColor: context.colors.onSurface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                minimumSize: const Size(0, 54),
                shape: const RoundedRectangleBorder(),
              ),
              child: Flex(
                direction: horizontal ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 4,
                children: [
                  Icon(action.icon, color: context.trainingAccent, size: 22),
                  if (horizontal)
                    Text(action.label, textAlign: TextAlign.center)
                  else
                    Flexible(child: Text(action.label)),
                ],
              ),
            ),
        ];
        return horizontal
            ? Row(
                children: [
                  for (final button in buttons) Expanded(child: button),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: buttons,
              );
      },
    ),
  );
}

class _WeekSummary extends StatelessWidget {
  const _WeekSummary({required this.stats});

  final TrainingStats stats;

  @override
  Widget build(BuildContext context) {
    final week = stats.week;
    final start = weekStart(stats.now);
    final days = List.generate(
      7,
      (i) => DateTime(start.year, start.month, start.day + i),
    );
    final counts = List.filled(7, 0);
    for (final workout in week) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        integer(workout['date']),
      );
      counts[date.weekday - DateTime.monday]++;
    }
    final busiest = counts.fold<int>(
      1,
      (max, count) => count > max ? count : max,
    );
    final local = MaterialLocalizations.of(context);
    const muted = Color(0xFFD5E2FF);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: glassEdition
              ? [Color(0xFF16131E), Color(0xFF624A7F)]
              : [Color(0xFF132453), Color(0xFF2351BE)],
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This week',
            style: TextStyle(
              color: Colors.white,
              fontSize: 27,
              height: 1.1,
              fontWeight: FontWeight.w900,
              letterSpacing: -.8,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            '${local.formatShortMonthDay(start)} – ${local.formatShortMonthDay(days.last)}',
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 17),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Stat(
                  value: '${week.length}',
                  label: 'Sessions with sets',
                  foreground: Colors.white,
                  secondary: muted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _Stat(
                  value: '${stats.weeklySets}',
                  label: 'Completed sets',
                  foreground: Colors.white,
                  secondary: muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          Row(
            children: [
              for (var i = 0; i < days.length; i++)
                Expanded(
                  child: Semantics(
                    label:
                        '${local.formatFullDate(days[i])}, ${counts[i]} ${counts[i] == 1 ? 'session' : 'sessions'}',
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 33,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: 16,
                              height: counts[i] == 0
                                  ? 4
                                  : 8 + 25 * counts[i] / busiest,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(5),
                                color: counts[i] == 0
                                    ? Colors.white38
                                    : glassEdition
                                    ? const Color(0xFFDCC4FF)
                                    : const Color(0xFF83E9FA),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          const ['M', 'T', 'W', 'T', 'F', 'S', 'S'][i],
                          style: TextStyle(
                            color: days[i].weekday == stats.now.weekday
                                ? Colors.white
                                : muted,
                            fontWeight: days[i].weekday == stats.now.weekday
                                ? FontWeight.w900
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.value,
    required this.label,
    this.foreground,
    this.secondary,
  });

  final String value, label;
  final Color? foreground, secondary;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        value,
        style: TextStyle(
          color: foreground ?? context.colors.onSurface,
          fontWeight: FontWeight.w900,
          letterSpacing: -.7,
          fontSize: 26,
          height: 1.12,
        ),
      ),
      const SizedBox(height: 4),
      Text(label, style: TextStyle(color: secondary ?? context.subtle)),
    ],
  );
}

class _ProgressLink extends StatelessWidget {
  const _ProgressLink({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
    leading: CircleAvatar(
      backgroundColor: context.colors.primaryContainer,
      foregroundColor: context.colors.onPrimaryContainer,
      child: Icon(icon, size: 21),
    ),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

class _ProgressPage extends StatelessWidget {
  const _ProgressPage({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(top: false, child: child),
  );
}

class _Records extends StatefulWidget {
  const _Records({
    required this.store,
    required this.openWorkout,
    required this.openExercise,
    required this.pickExercise,
  });

  final RoutineStore store;
  final Future<void> Function(Json) openWorkout;
  final Future<void> Function(int) openExercise;
  final VoidCallback pickExercise;

  @override
  State<_Records> createState() => _RecordsState();
}

class _RecordsState extends State<_Records> {
  bool _showLoads = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final workouts = widget.store.workouts;
      final bests = _showLoads ? const <Json>[] : personalBests(workouts);
      final loads = _showLoads
          ? (TrainingStats(workouts).records.entries
                .where((entry) => entry.value > 0)
                .toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
          : const <MapEntry<int, double>>[];
      final names = _showLoads
          ? {
              for (final entry in widget.store.catalog)
                integer(entry['id']): entry['name'],
            }
          : const <int, Object?>{};
      final count = _showLoads ? loads.length : bests.length;
      return CustomScrollView(
        key: PageStorageKey(_showLoads),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
            sliver: SliverList.list(
              children: [
                Card(
                  child: _ProgressLink(
                    icon: Icons.search,
                    title: 'Exercise history',
                    subtitle: 'Find an exercise and view its trend',
                    onTap: widget.pickExercise,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Personal bests'),
                      selected: !_showLoads,
                      onSelected: (_) => setState(() => _showLoads = false),
                    ),
                    ChoiceChip(
                      label: const Text('Best weighted loads'),
                      selected: _showLoads,
                      onSelected: (_) => setState(() => _showLoads = true),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            sliver: count == 0
                ? SliverToBoxAdapter(
                    child: Panel(
                      child: Text(
                        _showLoads
                            ? 'Log weighted sets to start your record book.'
                            : 'Your records will appear as you log sessions.',
                      ),
                    ),
                  )
                : SliverList.separated(
                    itemCount: count,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (context, index) {
                      if (!_showLoads) {
                        return _recordTile(context, bests[index]);
                      }
                      final load = loads[index];
                      return ListTile(
                        title: Text(
                          '${names[load.key] ?? widget.store.exercise(load.key)['name']}',
                        ),
                        subtitle: Text(
                          widget.store.weight(load.value),
                          style: TextStyle(color: context.trainingAccent),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => widget.openExercise(load.key),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );

  Widget _recordTile(BuildContext context, Json record) {
    final workout = Map<String, dynamic>.from(record['workout']);
    final result = switch (record['kind']) {
      'time' => friendlyDuration(integer(record['value']) ~/ 1000),
      'seconds' => friendlyDuration(integer(record['value'])),
      'distance' => '${(number(record['value']) / 1000).toStringAsFixed(2)} km',
      _ => '${integer(record['value'])} reps',
    };
    return ListTile(
      leading: Icon(Icons.emoji_events_outlined, color: context.trainingAccent),
      title: Text('${record['title']}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            result,
            style: TextStyle(
              color: context.trainingAccent,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text('${dateLabel(integer(workout['date']))} · ${workout['name']}'),
          if (record['kind'] == 'time')
            Text(
              'Fastest measured stretch of the run, excluding manual pauses.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => widget.openWorkout(workout),
    );
  }
}

class _TrainingBreakdown extends StatelessWidget {
  const _TrainingBreakdown({required this.store});

  final RoutineStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final stats = store.stats;
      final muscles =
          stats
              .muscles(workingOnly: true)
              .entries
              .where((entry) => entry.value > 0)
              .toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      final maxSets = muscles.firstOrNull?.value ?? 1;
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
        children: [
          const Section('Lifetime totals'),
          Panel(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _Stat(
                    value: '${stats.valid.length}',
                    label: 'Sessions with sets',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _Stat(
                    value: store.weight(stats.totalVolume),
                    label: 'Training volume',
                  ),
                ),
              ],
            ),
          ),
          const Section('Muscle groups'),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Working sets this week',
                  style: TextStyle(color: context.subtle),
                ),
                if (muscles.isEmpty) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Complete working sets to see which muscles you trained.',
                  ),
                ],
                for (final muscle in muscles) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(child: Text(muscle.key)),
                      const SizedBox(width: 8),
                      Text(
                        '${muscle.value} sets',
                        style: TextStyle(color: context.insightAccent),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: muscle.value / maxSets,
                      color: context.insightAccent,
                      minHeight: 6,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
}
