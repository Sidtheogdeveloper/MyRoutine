import 'package:flutter/material.dart';

import 'cardio_tracker.dart';
import 'cardio_data.dart';
import 'duration_fields.dart';
import 'training_features.dart';
import 'models.dart';
import 'theme.dart';

class CardioGoals extends StatelessWidget {
  const CardioGoals({
    super.key,
    required this.settings,
    required this.meters,
    required this.millis,
  });
  final Json settings;
  final double meters;
  final int millis;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final goal in [
        ('Distance', number(settings['goalMeters']), meters, 'km'),
        ('Time', number(settings['goalSeconds']), millis / 1000, 'min'),
      ])
        if (goal.$2 > 0)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${goal.$1} goal · ${goal.$4 == 'km' ? '${(goal.$2 / 1000).toStringAsFixed(2)} km' : friendlyDuration(goal.$2.toInt())}${goal.$3 >= goal.$2 ? ' · Reached!' : ''}',
                  style: TextStyle(color: goal.$3 >= goal.$2 ? lime : purple),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: (goal.$3 / goal.$2).clamp(0, 1),
                  color: lime,
                ),
              ],
            ),
          ),
      if (settings['audioCues'] == true)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'Audio on · every km, every 5 min, and goals',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ),
    ],
  );
}

class CardioSplits extends StatelessWidget {
  const CardioSplits({super.key, required this.cardio});
  final Json cardio;
  @override
  Widget build(BuildContext context) {
    final splits = kilometreSplits(cardio);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Section('Kilometre splits'),
        if (splits.isEmpty)
          const Text(
            'Splits appear as you move. Older sessions without split samples keep their route and totals.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        for (final split in splits)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              spacing: 20,
              runSpacing: 6,
              children: [
                Text(
                  split['complete'] == true
                      ? 'Km ${split['km']}'
                      : '${(number(split['meters']) / 1000).toStringAsFixed(2)} km · partial',
                  style: const TextStyle(color: purple),
                ),
                Text(friendlyDuration(integer(split['millis']) ~/ 1000)),
                Text(
                  '${cardioPace(number(split['meters']), integer(split['millis']))} /km',
                  style: const TextStyle(color: Colors.white60),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class CardioSetup extends StatefulWidget {
  const CardioSetup({super.key, required this.tracker});
  final CardioTracker tracker;
  @override
  State<CardioSetup> createState() => _CardioSetupState();
}

class _CardioSetupState extends State<CardioSetup> {
  late TextEditingController distance, minutes, seconds;
  late bool audio;
  bool saving = false;
  String? error;
  @override
  void initState() {
    super.initState();
    final settings = widget.tracker.preferences,
        duration = integer(settings['goalSeconds']);
    distance = TextEditingController(
      text: number(settings['goalMeters']) == 0
          ? ''
          : '${number(settings['goalMeters']) / 1000}',
    );
    minutes = TextEditingController(text: '${duration ~/ 60}');
    seconds = TextEditingController(text: '${duration % 60}');
    audio = settings['audioCues'] == true;
  }

  @override
  void dispose() {
    distance.dispose();
    minutes.dispose();
    seconds.dispose();
    super.dispose();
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
        const Text(
          'Goals & audio cues',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: distance,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Distance goal (km)',
            hintText: 'Leave empty for no goal',
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: minutes,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Goal minutes'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: seconds,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Goal seconds'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'Use 0:00 for no time goal. Reaching a goal keeps recording until you finish.',
          style: TextStyle(color: Colors.white60),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Spoken audio cues'),
          subtitle: const Text(
            'Distance, time and pace every km or 5 min, plus goal alerts',
          ),
          value: audio,
          onChanged: (value) => setState(() => audio = value),
        ),
        TextButton.icon(
          onPressed: widget.tracker.testAudio,
          icon: const Icon(Icons.volume_up_outlined),
          label: const Text('Test voice'),
        ),
        const Text(
          'Uses your device’s speech engine and media volume. An installed voice may be needed.',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
        if (error != null) Text(error!, style: const TextStyle(color: orange)),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: saving
              ? null
              : () async {
                  final km = distance.text.trim().isEmpty
                      ? 0.0
                      : double.tryParse(distance.text);
                  final duration = parseDuration(minutes.text, seconds.text);
                  if (km == null ||
                      !km.isFinite ||
                      km < 0 ||
                      km > 1000 ||
                      duration == null) {
                    setState(
                      () => error = 'Enter a valid distance and minutes/seconds (up to 24 hours).',
                    );
                    return;
                  }
                  setState(() => saving = true);
                  try {
                    await widget.tracker.configure({
                      'goalMeters': km * 1000,
                      'goalSeconds': duration,
                      'audioCues': audio,
                    });
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    if (mounted) setState(() => error = '$e');
                  } finally {
                    if (mounted) setState(() => saving = false);
                  }
                },
          child: const Text('Save goals & audio'),
        ),
      ],
    ),
  );
}
