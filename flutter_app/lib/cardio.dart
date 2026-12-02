import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'cardio_data.dart';
import 'ai_features.dart';
import 'cardio_tracker.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'cardio_extras.dart';
import 'route_map.dart';
import 'online_workout_ai.dart';

IconData cardioIcon(String activity) => switch (activity) {
  'Cycling' => Icons.directions_bike,
  'Walking' => Icons.directions_walk,
  'Hiking' => Icons.hiking,
  _ => Icons.directions_run,
};

class CardioPage extends StatelessWidget {
  const CardioPage({super.key, required this.tracker, this.openDetails});
  final CardioTracker tracker;
  final Future<void> Function(Json)? openDetails;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([tracker, tracker.store]),
    builder: (context, _) {
      final t = tracker, track = t.track;
      final history = t.store.workouts
          .where((w) => w['cardio'] != null)
          .toList();
      final week = weekStart(DateTime.now()).millisecondsSinceEpoch;
      final thisWeek = history.where((w) => integer(w['date']) >= week);
      final total = thisWeek.fold<double>(
        0,
        (m, w) => m + number(w['cardio']['distanceMeters']),
      );
      return ListView(
        key: const PageStorageKey('cardio'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          const PageHeading(
            'Outdoor cardio',
            'Track a run, walk, ride, or hike.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final activity in cardioActivities)
                ChoiceChip(
                  avatar: Icon(cardioIcon(activity), size: 18),
                  label: Text(activity),
                  selected: t.selectedActivity == activity,
                  onSelected: t.hasSession || t.busy
                      ? null
                      : (_) {
                          t.selectedActivity = activity;
                          t.notifyActivityChanged();
                        },
                ),
            ],
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: t.busy
                ? null
                : () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => CardioSetup(tracker: t),
                  ),
            icon: const Icon(Icons.flag_outlined),
            label: const Text('Goals & audio cues'),
          ),
          Card(
            color: context.colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        t.running ? Icons.gps_fixed : Icons.route,
                        color: context.colors.onPrimaryContainer,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t.busy ? 'Please wait…' : t.gpsStatus,
                          style: TextStyle(
                            color: context.colors.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (t.error != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      t.error!,
                      style: TextStyle(color: context.cautionAccent),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: Geolocator.openAppSettings,
                          child: const Text('App settings'),
                        ),
                        TextButton(
                          onPressed: Geolocator.openLocationSettings,
                          child: const Text('Location settings'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text(
                    (track?.meters ?? 0) / 1000 < 10
                        ? '${((track?.meters ?? 0) / 1000).toStringAsFixed(2)} km'
                        : '${((track?.meters ?? 0) / 1000).toStringAsFixed(1)} km',
                    style: TextStyle(
                      fontSize: 51,
                      fontWeight: FontWeight.w900,
                      height: 1.08,
                      letterSpacing: -2,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: context.colors.onPrimaryContainer,
                    ),
                  ),
                  Text(
                    'DISTANCE',
                    style: TextStyle(
                      color: context.subtle,
                      letterSpacing: 2,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 20),
                  CardioMetrics(
                    activity: t.selectedActivity,
                    meters: track?.meters ?? 0,
                    millis: t.elapsedMillis,
                    steps: track?.data['steps'] as int?,
                    foreground: context.colors.onPrimaryContainer,
                  ),
                  if (t.stepCountingUnavailable)
                    const Text(
                      'Step counting is unavailable for this recording.',
                    ),
                  if (t.liveWarning != null)
                    Text(
                      t.liveWarning!,
                      style: TextStyle(color: context.cautionAccent),
                    ),
                  if (t.liveWarning != null)
                    TextButton(
                      onPressed: Geolocator.openAppSettings,
                      child: const Text('Notification settings'),
                    ),
                  CardioGoals(
                    settings: t.preferences,
                    meters: track?.meters ?? 0,
                    millis: t.elapsedMillis,
                  ),
                  if (t.audioWarning != null)
                    Text(
                      t.audioWarning!,
                      style: TextStyle(color: context.cautionAccent),
                    ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        onPressed: t.busy
                            ? null
                            : () async {
                                if (t.autoPaused) {
                                  await t.resumeAutoPause();
                                } else if (t.running) {
                                  await t.pause();
                                } else {
                                  await t.startOrResume();
                                }
                              },
                        icon: Icon(t.running ? Icons.pause : Icons.play_arrow),
                        label: Text(
                          t.autoPaused
                              ? 'Resume now'
                              : t.running
                              ? 'Pause'
                              : track == null
                              ? 'Start ${t.selectedActivity.toLowerCase()}'
                              : 'Resume',
                        ),
                      ),
                      if (t.autoPaused)
                        TextButton(
                          onPressed: t.busy ? null : t.pause,
                          child: const Text('Pause manually'),
                        ),
                      if (track != null)
                        OutlinedButton.icon(
                          onPressed: t.busy
                              ? null
                              : () async {
                                  final workout = await t.finish();
                                  if (workout != null && context.mounted) {
                                    message(
                                      context,
                                      'Cardio saved to your workout history.',
                                    );
                                    await showCardioDetails(
                                      context,
                                      t.store,
                                      workout,
                                    );
                                  }
                                },
                          icon: const Icon(Icons.check),
                          label: const Text('Finish & save'),
                        ),
                      if (track != null)
                        TextButton(
                          onPressed: t.busy
                              ? null
                              : () async {
                                  if (await confirm(
                                    context,
                                    'Discard cardio session?',
                                    'This session’s recorded time and route will be removed.',
                                    action: 'Discard',
                                  )) {
                                    await t.discard();
                                  }
                                },
                          child: Text(
                            'Discard',
                            style: TextStyle(color: context.cautionAccent),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  CardioRoute(points: track?.points ?? []),
                  StreetMapButton(points: track?.points ?? [], tracker: t),
                  if (track != null)
                    CardioSplits(
                      cardio: {...track.data, 'elapsedMillis': t.elapsedMillis},
                    ),
                  const SizedBox(height: 16),
                  if (track == null)
                    Padding(
                      padding: EdgeInsets.only(bottom: 16),
                      child: Text(
                        'Head outdoors for GPS. Start records your time and route, even with the screen locked. Pause stops both.',
                        style: TextStyle(color: context.subtle),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '${(total / 1000).toStringAsFixed(2)} km this week · ${thisWeek.length} sessions',
            style: TextStyle(
              color: context.insightAccent,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Section('Recent cardio'),
          if (history.isEmpty)
            const Panel(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Your saved runs, walks, rides and hikes will appear here.',
                ),
              ),
            ),
          for (final w in history)
            Panel(
              child: ListTile(
                leading: Icon(
                  cardioIcon('${w['cardio']['activity']}'),
                  color: context.trainingAccent,
                ),
                title: Text('${w['cardio']['activity']}'),
                subtitle: Text(
                  '${dateLabel(integer(w['date']))} · ${(number(w['cardio']['distanceMeters']) / 1000).toStringAsFixed(2)} km · ${cardioTime(integer(w['cardio']['elapsedMillis']))}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    openDetails?.call(w) ??
                    showCardioDetails(context, t.store, w),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'GPS runs only during a session you start. Routes stay on this device and are included in full backups. If the app is closed by the system, reopen to recover the last saved progress as paused.',
            style: TextStyle(color: context.subtle, fontSize: 12),
          ),
        ],
      );
    },
  );
}

class CardioMetrics extends StatelessWidget {
  const CardioMetrics({
    super.key,
    required this.activity,
    required this.meters,
    required this.millis,
    this.steps,
    this.foreground,
  });
  final String activity;
  final double meters;
  final int millis;
  final int? steps;
  final Color? foreground;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 30,
    runSpacing: 16,
    children: [
      _metric(context, 'TIME', cardioTime(millis)),
      if (steps != null) _metric(context, 'STEPS', '$steps'),
      _metric(
        context,
        activity == 'Cycling' ? 'AVG SPEED · KM/H' : 'AVG PACE · MIN/KM',
        activity == 'Cycling'
            ? meters >= 20 && millis > 0
                  ? (meters * 3600 / millis).toStringAsFixed(1)
                  : '—'
            : cardioPace(meters, millis),
      ),
    ],
  );
  Widget _metric(BuildContext context, String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        value,
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w800,
          color: foreground,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      Text(
        label,
        style: TextStyle(
          color: foreground ?? context.subtle,
          fontSize: 10,
          letterSpacing: .7,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

Future<void> showCardioDetails(
  BuildContext context,
  RoutineStore store,
  Json workout,
) async {
  final c = Map<String, dynamic>.from(workout['cardio']);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => SizedBox(
      height: MediaQuery.sizeOf(sheet).height * .8,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          PageHeading(
            '${c['activity']}',
            '${dateLabel(integer(workout['date']))} · GPS session',
          ),
          Text(
            '${(number(c['distanceMeters']) / 1000).toStringAsFixed(2)} km',
            style: TextStyle(
              fontSize: 44,
              fontWeight: FontWeight.w900,
              color: context.trainingAccent,
            ),
          ),
          const SizedBox(height: 20),
          CardioMetrics(
            activity: '${c['activity']}',
            meters: number(c['distanceMeters']),
            millis: integer(c['elapsedMillis']),
            steps: c['steps'] as int?,
          ),
          Panel(
            child: AiAction(
              title: c['activity'] == 'Running'
                  ? 'Show run recap'
                  : 'Show cardio recap',
              answer: (_) => workoutAdviceOnline(
                context,
                'cardio',
                cardioAiData(store, workout),
              ),
              result: aiNarrative,
            ),
          ),
          const SizedBox(height: 24),
          CardioRoute(points: rows(c['points'])),
          StreetMapButton(points: rows(c['points'])),
          CardioGoals(
            settings: c,
            meters: number(c['distanceMeters']),
            millis: integer(c['elapsedMillis']),
          ),
          CardioSplits(cardio: c),
          const SizedBox(height: 12),
          Text(
            'Route trace · gaps mark pauses or missing GPS. Pace and speed exclude manual and automatic pauses.',
            style: TextStyle(color: context.subtle),
          ),
          const SizedBox(height: 24),
          TextButton.icon(
            icon: const Icon(Icons.delete_outline),
            label: const Text('Delete cardio session'),
            onPressed: () async {
              if (!await confirm(
                sheet,
                'Delete cardio session?',
                'Its route and workout entry will be removed.',
                action: 'Delete',
              )) {
                return;
              }
              try {
                await store.deleteWorkout(workout);
                if (!sheet.mounted || !context.mounted) return;
                Navigator.pop(sheet);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text('Cardio session deleted'),
                    action: SnackBarAction(
                      label: 'Undo',
                      onPressed: () async {
                        try {
                          await store.undoDelete(workout);
                        } catch (e) {
                          if (context.mounted) {
                            message(context, 'Could not restore session: $e');
                          }
                        }
                      },
                    ),
                  ),
                );
              } catch (e) {
                if (sheet.mounted) {
                  message(sheet, 'Could not delete session: $e');
                }
              }
            },
          ),
        ],
      ),
    ),
  );
}

class CardioRoute extends StatelessWidget {
  const CardioRoute({super.key, required this.points});
  final List<Json> points;
  @override
  Widget build(BuildContext context) => Semantics(
    label: points.isEmpty
        ? 'No GPS route yet'
        : 'GPS route preview, ${points.length} recorded points',
    child: Container(
      width: double.infinity,
      height: 210,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(18),
      ),
      child: points.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.route, color: context.insightAccent, size: 34),
                  const SizedBox(height: 10),
                  Text(
                    'Your route will appear here',
                    style: TextStyle(color: context.subtle),
                  ),
                ],
              ),
            )
          : CustomPaint(
              painter: _RoutePainter(
                points,
                context.trainingAccent,
                context.insightAccent,
                context.colors.outlineVariant,
                Theme.of(context).scaffoldBackgroundColor,
              ),
            ),
    ),
  );
}

class _RoutePainter extends CustomPainter {
  _RoutePainter(
    this.points,
    this.route,
    this.origin,
    this.gridColor,
    this.canvasColor,
  );
  final List<Json> points;
  final Color route, origin, gridColor, canvasColor;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor.withValues(alpha: .55)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 28) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 28) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (points.isEmpty) return;
    final lon = number(points.first['lon']);
    final cosine = math.cos(number(points.first['lat']) * math.pi / 180);
    final raw = points
        .map(
          (p) => Offset(
            ((number(p['lon']) - lon + 540) % 360 - 180) * cosine,
            -number(p['lat']),
          ),
        )
        .toList();
    var minX = raw.first.dx, maxX = minX, minY = raw.first.dy, maxY = minY;
    for (final p in raw) {
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    final scale = math.min(
      (size.width - 48) / math.max(maxX - minX, .0001),
      (size.height - 48) / math.max(maxY - minY, .0001),
    );
    final center = Offset((minX + maxX) / 2, (minY + maxY) / 2);
    final displayed = raw
        .map(
          (p) => (p - center) * scale + Offset(size.width / 2, size.height / 2),
        )
        .toList();
    final line = Paint()
      ..color = route
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < displayed.length; i++) {
      if (points[i]['segment'] == points[i - 1]['segment']) {
        canvas.drawLine(displayed[i - 1], displayed[i], line);
      }
    }
    canvas.drawCircle(displayed.first, 6, Paint()..color = origin);
    canvas.drawCircle(displayed.last, 6, Paint()..color = route);
    canvas.drawCircle(displayed.last, 2, Paint()..color = canvasColor);
  }

  @override
  bool shouldRepaint(covariant _RoutePainter old) => true;
}
