import 'dart:math';

import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'chart_data.dart';

class TrendChart extends StatefulWidget {
  final List<Json> workouts;
  final RoutineStore store;
  final int? exerciseId;
  final String? metric;
  const TrendChart({
    super.key,
    required this.workouts,
    required this.store,
    this.exerciseId,
    this.metric,
  });
  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int range = 30;
  ChartSample? selected;
  @override
  Widget build(BuildContext context) {
    final entry = widget.exerciseId == null
        ? null
        : widget.workouts
              .expand((w) => rows(w['entries']))
              .where((e) => e['id'] == widget.exerciseId)
              .firstOrNull;
    final metric =
        widget.metric ??
        (entry == null
            ? 'volume'
            : switch (loggingMode(entry)) {
                'Bodyweight' => 'reps',
                'Assisted' => 'assistance',
                'Timed' => 'seconds',
                'Cardio' => 'distance',
                _ => 'strength',
              });
    final now = DateTime.now(),
        start = DateTime(now.year, now.month, now.day - range + 1);
    final samples = trendSamples(
      workouts: widget.workouts,
      bodyweights: rows(widget.store.data['bodyweights']),
      metric: metric,
      exerciseId: widget.exerciseId,
      now: now,
      days: range,
    );
    final weighted = [
      'volume',
      'strength',
      'bodyweight',
      'assistance',
    ].contains(metric);
    final displayed = samples
        .map(
          (s) => ChartSample(
            s.date,
            weighted ? widget.store.displayWeight(s.value) : s.value,
          ),
        )
        .toList();
    final title = switch (metric) {
      'bodyweight' => 'Bodyweight (${widget.store.unit})',
      'consistency' => range >= 90 ? 'Sessions per week' : 'Sessions per day',
      'strength' => 'Estimated 1RM (${widget.store.unit})',
      'reps' => 'Best repetitions',
      'seconds' => 'Longest hold (seconds)',
      'distance' => 'Longest distance (km)',
      'assistance' => 'Least assistance (${widget.store.unit})',
      _ => 'Training volume (${widget.store.unit})',
    };
    final peak = displayed.fold<double>(0, (v, s) => max(v, s.value)),
        hasData =
            displayed.isNotEmpty &&
            (['bodyweight', 'assistance'].contains(metric) || peak > 0);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final d in [7, 30, 90, 365])
                ChoiceChip(
                  label: Text(
                    d == 365
                        ? '1 year'
                        : d == 30
                        ? '1 month'
                        : d == 90
                        ? '3 months'
                        : '7 days',
                  ),
                  selected: range == d,
                  onSelected: (_) => setState(() {
                    range = d;
                    selected = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(title, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 10),
          if (!hasData)
            const SizedBox(
              height: 140,
              child: Center(child: Text('No activity in this period.')),
            )
          else
            LayoutBuilder(
              builder: (c, constraints) => GestureDetector(
                onTapDown: (details) {
                  final ratio =
                      (details.localPosition.dx / constraints.maxWidth).clamp(
                        0.0,
                        1.0,
                      );
                  final timestamp =
                      start.millisecondsSinceEpoch +
                      (now.millisecondsSinceEpoch -
                              start.millisecondsSinceEpoch) *
                          ratio;
                  final nearest = displayed.reduce(
                    (a, b) =>
                        (a.date.millisecondsSinceEpoch - timestamp).abs() <
                            (b.date.millisecondsSinceEpoch - timestamp).abs()
                        ? a
                        : b,
                  );
                  setState(() => selected = nearest);
                },
                child: SizedBox(
                  height: 160,
                  width: double.infinity,
                  child: Semantics(
                    label:
                        '$title. Peak ${peak.toStringAsFixed(1)}. Tap to inspect dates.',
                    child: CustomPaint(
                      painter: _TrendPainter(
                        displayed,
                        start,
                        now,
                        zeroBase: metric != 'bodyweight',
                        bars: metric == 'consistency',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 10),
          if (selected != null)
            Text(
              '${dateLabel(selected!.date.millisecondsSinceEpoch)} · ${selected!.value.toStringAsFixed(1)}${weighted ? ' ${widget.store.unit}' : ''}',
              style: const TextStyle(color: lime),
            ),
          Wrap(
            spacing: 14,
            children: [
              Text(
                dateLabel(start.millisecondsSinceEpoch),
                style: const TextStyle(fontSize: 11),
              ),
              Text(
                'Peak ${peak.toStringAsFixed(1)}',
                style: const TextStyle(color: lime),
              ),
              const Text('Today', style: TextStyle(fontSize: 11)),
            ],
          ),
          if (metric == 'bodyweight')
            const Text(
              'Only recorded check-ins are plotted.',
              style: TextStyle(fontSize: 11, color: Colors.white54),
            ),
          if (metric == 'volume')
            const Text(
              'Bodyweight/assisted volume uses recorded session bodyweight as an estimate.',
              style: TextStyle(fontSize: 11, color: Colors.white54),
            ),
        ],
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<ChartSample> samples;
  final DateTime start, end;
  final bool zeroBase, bars;
  _TrendPainter(
    this.samples,
    this.start,
    this.end, {
    required this.zeroBase,
    required this.bars,
  });
  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty) return;
    var low = zeroBase ? 0.0 : samples.map((s) => s.value).reduce(min),
        high = samples.map((s) => s.value).reduce(max);
    if (high <= low) {
      low = max(0, low - 1);
      high += 1;
    } else if (!zeroBase) {
      final margin = (high - low) * .1;
      low -= margin;
      high += margin;
    }
    final grid = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path(),
        paint = Paint()
          ..color = lime
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
    for (var i = 0; i < samples.length; i++) {
      final sample = samples[i],
          x =
              ((sample.date.millisecondsSinceEpoch -
                          start.millisecondsSinceEpoch) /
                      max(
                        1,
                        end.millisecondsSinceEpoch -
                            start.millisecondsSinceEpoch,
                      ) *
                      size.width)
                  .clamp(0.0, size.width),
          y =
              (size.height - 6) -
              (sample.value - low) / (high - low) * (size.height - 12);
      if (bars) {
        canvas.drawRect(
          Rect.fromLTRB(max(0, x - 3), y, min(size.width, x + 3), size.height),
          Paint()..color = purple,
        );
      } else {
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        if (samples.length < 40) {
          canvas.drawCircle(Offset(x, y), 3, Paint()..color = lime);
        }
      }
    }
    if (!bars) canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => true;
}
