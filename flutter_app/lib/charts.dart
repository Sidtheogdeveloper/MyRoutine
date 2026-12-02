import 'dart:math';

import 'package:flutter/material.dart';

import 'chart_data.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';

class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.workouts,
    required this.store,
    this.exerciseId,
    this.metric,
    this.embedded = false,
  });

  final List<Json> workouts;
  final RoutineStore store;
  final int? exerciseId;
  final String? metric;
  final bool embedded;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  static const _periods = {
    7: '7 days',
    30: '1 month',
    90: '3 months',
    365: '1 year',
  };
  int _range = 30;
  DateTime? _selectedDate;

  @override
  void didUpdateWidget(covariant TrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.metric != widget.metric ||
        oldWidget.exerciseId != widget.exerciseId) {
      _selectedDate = null;
    }
  }

  String _metric() {
    if (widget.metric case final metric?) return metric;
    final entry = widget.exerciseId == null
        ? null
        : widget.workouts
              .expand((workout) => rows(workout['entries']))
              .where((exercise) => integer(exercise['id']) == widget.exerciseId)
              .firstOrNull;
    if (entry == null) return 'volume';
    return switch (loggingMode(entry)) {
      'Bodyweight' => 'reps',
      'Assisted' => 'assistance',
      'Timed' => 'seconds',
      'Cardio' => 'distance',
      _ => 'strength',
    };
  }

  @override
  Widget build(BuildContext context) {
    final metric = _metric();
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - _range + 1);
    final dateLabels = MaterialLocalizations.of(context);
    final bars = metric == 'consistency';
    final bodyweight = metric == 'bodyweight';
    final weighted = const [
      'volume',
      'strength',
      'bodyweight',
      'assistance',
    ].contains(metric);
    final title = switch (metric) {
      'bodyweight' => 'Bodyweight trend',
      'consistency' => _range >= 90 ? 'Sessions per week' : 'Sessions per day',
      'strength' => 'Estimated 1RM',
      'reps' => 'Best repetitions',
      'seconds' => 'Longest hold',
      'distance' => 'Longest distance',
      'assistance' => 'Least assistance',
      _ => 'Training volume',
    };
    final unit = weighted
        ? widget.store.unit
        : switch (metric) {
            'seconds' => 's',
            'distance' => 'km',
            'reps' => 'reps',
            _ => '',
          };
    String formatted(double value) {
      final amount = weighted || metric == 'distance'
          ? value.toStringAsFixed(1)
          : value.round().toString();
      return unit.isEmpty ? amount : '$amount $unit';
    }

    final samples =
        trendSamples(
              workouts: widget.workouts,
              bodyweights: rows(widget.store.data['bodyweights']),
              metric: metric,
              exerciseId: widget.exerciseId,
              now: now,
              days: _range,
            )
            .map(
              (sample) => ChartSample(
                sample.date,
                weighted
                    ? widget.store.displayWeight(sample.value)
                    : sample.value,
              ),
            )
            .toList();
    final peak = samples.fold<double>(
      0,
      (value, sample) => max(value, sample.value),
    );
    final hasData =
        samples.isNotEmpty &&
        (bodyweight || metric == 'assistance' || peak > 0);
    final selected = samples
        .where((sample) => sample.date == _selectedDate)
        .firstOrNull;
    final summary = !hasData
        ? null
        : switch (metric) {
            'bodyweight' => ('Latest check-in', samples.last.value),
            'assistance' => (
              'Least in period',
              samples.map((sample) => sample.value).reduce(min),
            ),
            'consistency' => (
              'Total sessions',
              samples.fold<double>(0, (total, sample) => total + sample.value),
            ),
            _ => ('Peak in period', peak),
          };
    final accent = bars ? context.insightAccent : context.trainingAccent;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            PopupMenuButton<int>(
              tooltip: 'Chart period',
              initialValue: _range,
              onSelected: (range) => setState(() {
                _range = range;
                _selectedDate = null;
              }),
              itemBuilder: (context) => [
                for (final entry in _periods.entries)
                  PopupMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _periods[_range]!,
                      style: TextStyle(color: context.subtle),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down,
                      size: 19,
                      color: context.subtle,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (!hasData)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 23),
            child: Column(
              children: [
                Icon(
                  bodyweight ? Icons.monitor_weight_outlined : Icons.show_chart,
                  color: context.subtle,
                ),
                const SizedBox(height: 8),
                Text(
                  bodyweight
                      ? 'No bodyweight check-ins in this period.'
                      : 'No activity in this period.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.subtle),
                ),
              ],
            ),
          )
        else if (summary != null) ...[
          Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selected == null
                      ? summary.$1
                      : dateLabels.formatMediumDate(selected.date),
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: context.subtle),
                ),
                Text(
                  formatted(selected?.value ?? summary.$2),
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(color: accent, fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              void select(double dx) {
                final width = max(
                  1.0,
                  constraints.maxWidth - _TrendPainter.inset * 2,
                );
                final ratio = ((dx - _TrendPainter.inset) / width).clamp(
                  0.0,
                  1.0,
                );
                final first = start.millisecondsSinceEpoch;
                final last = now.millisecondsSinceEpoch;
                final timestamp = first + (last - first) * ratio;
                num distance(ChartSample sample) =>
                    (sample.date.millisecondsSinceEpoch.clamp(first, last) -
                            timestamp)
                        .abs();
                final closest = samples.reduce(
                  (a, b) => distance(a) <= distance(b) ? a : b,
                );
                if (_selectedDate != closest.date) {
                  setState(() => _selectedDate = closest.date);
                }
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => select(details.localPosition.dx),
                onHorizontalDragUpdate: (details) =>
                    select(details.localPosition.dx),
                child: Semantics(
                  label:
                      '$title chart, ${dateLabels.formatShortMonthDay(start)} to today',
                  child: SizedBox(
                    height: 124,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _TrendPainter(
                        samples,
                        start,
                        now,
                        selected: selected,
                        zeroBase: !bodyweight,
                        bars: bars,
                        accent: accent,
                        grid: context.colors.outlineVariant,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(
                dateLabels.formatShortMonthDay(start),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Text('Today', style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
          if (metric == 'volume')
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Bodyweight and assisted sets use your recorded bodyweight to estimate volume.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: context.subtle),
              ),
            ),
        ],
      ],
    );
    return widget.embedded ? content : Panel(child: content);
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(
    this.samples,
    this.start,
    this.end, {
    required this.selected,
    required this.zeroBase,
    required this.bars,
    required this.accent,
    required this.grid,
  });

  static const inset = 6.0;
  final List<ChartSample> samples;
  final DateTime start, end;
  final ChartSample? selected;
  final bool zeroBase, bars;
  final Color accent, grid;

  @override
  void paint(Canvas canvas, Size size) {
    var low = zeroBase
        ? 0.0
        : samples.map((sample) => sample.value).reduce(min);
    var high = samples.map((sample) => sample.value).reduce(max);
    if (high <= low) {
      low = max(0, low - 1);
      high += 1;
    } else if (!zeroBase) {
      final margin = (high - low) * .1;
      low -= margin;
      high += margin;
    }
    final baseline = size.height - inset;
    final guide = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = inset + (baseline - inset) * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), guide);
    }
    final span = max(1, end.difference(start).inMilliseconds);
    final plotWidth = max(1.0, size.width - inset * 2);
    Offset position(ChartSample sample) => Offset(
      inset +
          (sample.date.difference(start).inMilliseconds / span).clamp(
                0.0,
                1.0,
              ) *
              plotWidth,
      baseline - (sample.value - low) / (high - low) * (baseline - inset),
    );
    final points = samples.map(position).toList();
    final ink = Paint()..color = accent;
    if (bars) {
      final halfWidth = (plotWidth / samples.length * .28).clamp(1.5, 5.0);
      for (var i = 0; i < samples.length; i++) {
        if (samples[i].value == 0) continue;
        final point = points[i];
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              point.dx - halfWidth,
              point.dy,
              point.dx + halfWidth,
              baseline,
            ),
            const Radius.circular(3),
          ),
          ink,
        );
      }
    } else {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      final area = Path.from(path)
        ..lineTo(points.last.dx, baseline)
        ..lineTo(points.first.dx, baseline)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: .25),
              accent.withValues(alpha: .015),
            ],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = accent
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
      if (points.length < 16) {
        for (final point in points) {
          canvas.drawCircle(point, 2.8, ink);
        }
      }
    }
    if (selected case final sample?) {
      final point = position(sample);
      canvas.drawLine(
        Offset(point.dx, inset),
        Offset(point.dx, baseline),
        Paint()..color = accent.withValues(alpha: .6),
      );
      canvas.drawCircle(point, 4.5, ink);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => true;
}
