import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'planning.dart';
import 'workout.dart';

class TemplatesScreen extends StatelessWidget {
  final RoutineStore store;
  const TemplatesScreen({super.key, required this.store});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Workout templates'),
      actions: [
        IconButton(
          tooltip: 'Create template',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  RoutineEditor(store: store, day: 1, templateMode: true),
            ),
          ),
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: store,
      builder: (c, _) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Save a routine once, use it on any day. Exercise groups, rep ranges and rest settings travel with it.',
          ),
          const SizedBox(height: 14),
          if (rows(store.data['templates']).isEmpty)
            const Panel(
              child: Text(
                'No templates yet. Create one or save a weekly routine as a template.',
              ),
            ),
          ...rows(store.data['templates']).map(
            (t) => Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${t['name']}',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text('${rows(t['entries']).length} exercises'),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: () async {
                          if (store.draft != null &&
                              !await confirm(
                                context,
                                'Replace unfinished session?',
                                'This template will replace your saved draft.',
                                action: 'Replace',
                              )) {
                            return;
                          }
                          await store.start(
                            '${t['name']}',
                            store.prepare(rows(t['entries'])),
                          );
                          if (context.mounted) {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => WorkoutScreen(store: store),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Start'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => RoutineEditor(
                              store: store,
                              day: 1,
                              templateMode: true,
                              template: t,
                            ),
                          ),
                        ),
                        child: const Text('Edit'),
                      ),
                      TextButton(
                        onPressed: () async {
                          final day = await showDialog<int>(
                            context: context,
                            builder: (c) => SimpleDialog(
                              title: const Text('Assign template to a day'),
                              children: [
                                for (var i = 0; i < 7; i++)
                                  SimpleDialogOption(
                                    onPressed: () => Navigator.pop(c, i + 1),
                                    child: Text(days[i]),
                                  ),
                              ],
                            ),
                          );
                          if (day == null) return;
                          if (store.routine(day) != null &&
                              context.mounted &&
                              !await confirm(
                                context,
                                'Replace ${days[day - 1]} routine?',
                                'Your existing plan for that day will be replaced.',
                                action: 'Replace',
                              )) {
                            return;
                          }
                          (store.data['routines'] as Map)['$day'] = copyJson(t)
                            ..['rest'] = false;
                          await store.save();
                          if (context.mounted) {
                            message(context, 'Assigned to ${days[day - 1]}');
                          }
                        },
                        child: const Text('Copy to day'),
                      ),
                      TextButton(
                        onPressed: () async {
                          if (!await confirm(
                            context,
                            'Delete template?',
                            'Scheduled routines and saved workouts will be kept.',
                            action: 'Delete',
                          )) {
                            return;
                          }
                          await store.update(
                            'templates',
                            rows(store.data['templates'])
                                .where((v) => v['id'] != t['id'])
                                .toList(),
                          );
                        },
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
