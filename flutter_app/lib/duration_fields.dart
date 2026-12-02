import 'dart:async';

import 'package:flutter/material.dart';

import 'models.dart';
import 'theme.dart';

int holdMillis(Json set, [int? now]) =>
    (integer(set['holdElapsedMillis']) +
            (integer(set['holdStartedAt']) > 0
                ? (now ?? DateTime.now().millisecondsSinceEpoch) -
                      integer(set['holdStartedAt'])
                : 0))
        .clamp(0, 86400000);
void pauseHold(Json set, [int? now]) {
  set['holdElapsedMillis'] = holdMillis(set, now);
  set['holdStartedAt'] = 0;
}

void stopHold(Json set, [int? now]) {
  final millis = holdMillis(set, now);
  if (millis > 0) set['seconds'] = (millis / 1000).ceil();
  set['holdElapsedMillis'] = 0;
  set['holdStartedAt'] = 0;
}

String friendlyDuration(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
int? parseDuration(String minutes, String seconds) {
  final m = int.tryParse(minutes), s = int.tryParse(seconds);
  if (m == null ||
      s == null ||
      m < 0 ||
      s < 0 ||
      s > 59 ||
      m * 60 + s > 86400) {
    return null;
  }
  return m * 60 + s;
}

class DurationValue extends StatelessWidget {
  const DurationValue({
    super.key,
    required this.set,
    required this.label,
    required this.changed,
    this.timer = false,
  });
  final Json set;
  final String label;
  final VoidCallback changed;
  final bool timer;
  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    onPressed: () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DurationEditor(
        set: set,
        label: label,
        changed: changed,
        timer: timer,
      ),
    ),
    child: Wrap(
      spacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (timer)
          Icon(
            integer(set['holdStartedAt']) > 0
                ? Icons.timer
                : Icons.timer_outlined,
            size: 16,
          ),
        Text(
          friendlyDuration(
            integer(set['holdStartedAt']) > 0 ||
                    integer(set['holdElapsedMillis']) > 0
                ? holdMillis(set) ~/ 1000
                : integer(set['seconds']),
          ),
          semanticsLabel: '$label duration in minutes and seconds',
        ),
      ],
    ),
  );
}

class DurationEditor extends StatefulWidget {
  const DurationEditor({
    super.key,
    required this.set,
    required this.label,
    required this.changed,
    required this.timer,
  });
  final Json set;
  final String label;
  final VoidCallback changed;
  final bool timer;
  @override
  State<DurationEditor> createState() => _DurationEditorState();
}

class _DurationEditorState extends State<DurationEditor> {
  late final TextEditingController minutes, seconds;
  Timer? ticker;
  String? error;
  bool get running => integer(widget.set['holdStartedAt']) > 0;
  @override
  void initState() {
    super.initState();
    minutes = TextEditingController(
      text: '${integer(widget.set['seconds']) ~/ 60}',
    );
    seconds = TextEditingController(
      text: '${integer(widget.set['seconds']) % 60}',
    );
    ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted && running) setState(() {});
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    minutes.dispose();
    seconds.dispose();
    super.dispose();
  }

  void update(VoidCallback action) {
    setState(action);
    widget.changed();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      24,
      24,
      24,
      24 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        if (widget.timer) ...[
          const SizedBox(height: 20),
          Center(
            child: Text(
              friendlyDuration(holdMillis(widget.set) ~/ 1000),
              style: TextStyle(
                fontSize: 48,
                color: context.trainingAccent,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => update(() {
                  if (running) {
                    pauseHold(widget.set);
                  } else {
                    widget.set['holdStartedAt'] =
                        DateTime.now().millisecondsSinceEpoch;
                    widget.set['complete'] = false;
                  }
                }),
                icon: Icon(running ? Icons.pause : Icons.play_arrow),
                label: Text(
                  running
                      ? 'Pause hold'
                      : holdMillis(widget.set) > 0
                      ? 'Resume hold'
                      : 'Start hold',
                ),
              ),
              OutlinedButton(
                onPressed: holdMillis(widget.set) <= 0
                    ? null
                    : () => update(() {
                        stopHold(widget.set);
                        minutes.text =
                            '${integer(widget.set['seconds']) ~/ 60}';
                        seconds.text = '${integer(widget.set['seconds']) % 60}';
                      }),
                child: const Text('Stop & fill duration'),
              ),
              TextButton(
                onPressed: () => update(() {
                  widget.set['holdStartedAt'] = 0;
                  widget.set['holdElapsedMillis'] = 0;
                }),
                child: const Text('Reset timer'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Stop fills the duration. Check the set to mark it complete.',
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: minutes,
                enabled: !running,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Minutes'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: seconds,
                enabled: !running,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Seconds (0–59)'),
              ),
            ),
          ],
        ),
        if (error != null)
          Text(error!, style: TextStyle(color: context.cautionAccent)),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: running
              ? null
              : () {
                  final value = parseDuration(minutes.text, seconds.text);
                  if (value == null) {
                    setState(
                      () => error = 'Enter valid minutes and 0–59 seconds (up to 24 hours).',
                    );
                    return;
                  }
                  widget.set['seconds'] = value;
                  widget.set['holdStartedAt'] = 0;
                  widget.set['holdElapsedMillis'] = 0;
                  widget.changed();
                  Navigator.pop(context);
                },
          child: const Text('Use duration'),
        ),
      ],
    ),
  );
}
