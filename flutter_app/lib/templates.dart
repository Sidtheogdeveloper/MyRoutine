import 'package:flutter/material.dart';

import 'community_api.dart';
import 'community_sharing.dart';
import 'models.dart';
import 'ranked_search.dart';
import 'store.dart';
import 'theme.dart';
import 'planning.dart';
import 'workout.dart';

class TemplatesScreen extends StatefulWidget {
  final RoutineStore store;
  final CommunityAction? shareAction;
  const TemplatesScreen({super.key, required this.store, this.shareAction});

  @override
  State<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends State<TemplatesScreen> {
  String _query = '';
  String? _collection;
  RoutineStore get store => widget.store;
  List<Json> get collections => rows(store.data['templateCollections']);

  Future<String?> collectionName({String? initial}) async {
    var value = initial ?? '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(initial == null ? 'New collection' : 'Rename collection'),
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(labelText: 'Collection name'),
          onChanged: (text) => value = text,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<bool> saveCollections(List<Json> values) async {
    final previous = store.data['templateCollections'];
    try {
      await store.update('templateCollections', values);
      return true;
    } catch (_) {
      if (identical(store.data['templateCollections'], values)) {
        store.data['templateCollections'] = previous;
        if (mounted) setState(() {});
      }
      if (mounted) message(context, 'Could not save collections. Try again.');
      return false;
    }
  }

  Future<String?> createCollection() async {
    if (collections.length >= 100) {
      message(context, 'You can create up to 100 collections.');
      return null;
    }
    final name = await collectionName();
    if (name == null) return null;
    final duplicate = collections
        .where(
          (item) =>
              (item['name'] as String).toLowerCase() == name.toLowerCase(),
        )
        .firstOrNull;
    if (duplicate != null) return duplicate['id'] as String;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final saved = await saveCollections([
      ...collections,
      {'id': id, 'name': name, 'templates': <int>[]},
    ]);
    return saved ? id : null;
  }

  Future<void> bookmark(Json template) async {
    final id = integer(template['id']);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text(
                'Save to collections',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final item in collections)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item['name'] as String),
                  value: (item['templates'] as List? ?? []).contains(id),
                  onChanged: (checked) => saveCollections([
                    for (final current in collections)
                      if (current['id'] != item['id'])
                        current
                      else
                        {
                          ...current,
                          'templates': {
                            ...(current['templates'] as List? ?? []).where(
                              (value) => value != id,
                            ),
                            if (checked == true) id,
                          }.toList(),
                        },
                  ]),
                ),
              TextButton.icon(
                onPressed: () async {
                  Navigator.pop(sheet);
                  final collection = await createCollection();
                  if (collection == null) return;
                  await saveCollections([
                    for (final item in collections)
                      if (item['id'] == collection)
                        {
                          ...item,
                          'templates': {
                            ...(item['templates'] as List),
                            id,
                          }.toList(),
                        }
                      else
                        item,
                  ]);
                },
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('New collection'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> manageCollection(Json collection, String action) async {
    if (action == 'rename') {
      final name = await collectionName(initial: collection['name'] as String);
      if (name == null) return;
      if (collections.any(
        (item) =>
            item['id'] != collection['id'] &&
            (item['name'] as String).toLowerCase() == name.toLowerCase(),
      )) {
        if (mounted) {
          message(context, 'A collection with this name already exists.');
        }
        return;
      }
      await saveCollections([
        for (final item in collections)
          if (item['id'] == collection['id']) {...item, 'name': name} else item,
      ]);
    } else if (await confirm(
      context,
      'Delete collection?',
      'The templates in this collection stay in your library.',
      action: 'Delete',
    )) {
      await saveCollections(
        collections.where((item) => item['id'] != collection['id']).toList(),
      );
      if (mounted) setState(() => _collection = null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Workout templates'),
      actions: [
        IconButton(
          tooltip: 'New collection',
          onPressed: createCollection,
          icon: const Icon(Icons.create_new_folder_outlined),
        ),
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
      builder: (c, _) {
        final templates = rows(store.data['templates']);
        final active = collections
            .where((item) => item['id'] == _collection)
            .firstOrNull;
        final bookmarked = (active?['templates'] as List? ?? []).toSet();
        final matches =
            searchWorkoutTemplates(
                  templates,
                  RankedSearch(_query),
                  store.catalog,
                )
                .where(
                  (template) =>
                      active == null || bookmarked.contains(template['id']),
                )
                .toList();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Save a routine once, use it on any day. Exercise groups, rep ranges and rest settings travel with it.',
            ),
            const SizedBox(height: 14),
            if (collections.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('All templates'),
                    selected: active == null,
                    onSelected: (_) => setState(() => _collection = null),
                  ),
                  for (final item in collections)
                    ChoiceChip(
                      label: Text(item['name'] as String),
                      selected: item['id'] == active?['id'],
                      onSelected: (_) =>
                          setState(() => _collection = item['id'] as String),
                    ),
                ],
              ),
              if (active != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: PopupMenuButton<String>(
                    tooltip: 'Collection options',
                    onSelected: (value) => manageCollection(active, value),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'rename',
                        child: Text('Rename collection'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete collection'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
            ],
            if (templates.isNotEmpty) ...[
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Search workout templates',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 14),
            ],
            if (templates.isEmpty)
              const Panel(
                child: Text(
                  'No templates yet. Create one or save a weekly routine as a template.',
                ),
              ),
            if (templates.isNotEmpty && matches.isEmpty)
              Panel(
                child: Text(
                  active != null && _query.isEmpty
                      ? 'Save templates to this collection using their bookmark button.'
                      : 'No templates match your search.',
                ),
              ),
            ...matches.map(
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
                    if (templateAttributionLabel(t) case final label?)
                      Text(
                        label,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () => bookmark(t),
                          icon: Icon(
                            collections.any(
                                  (item) => (item['templates'] as List? ?? [])
                                      .contains(t['id']),
                                )
                                ? Icons.bookmark
                                : Icons.bookmark_border,
                          ),
                          label: const Text('Collections'),
                        ),
                        if (widget.shareAction case final action?)
                          TextButton.icon(
                            onPressed: () => shareWorkoutTemplate(
                              context,
                              action: action,
                              store: store,
                              template: t,
                            ),
                            icon: const Icon(Icons.send_outlined),
                            label: const Text('Send to someone'),
                          ),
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
                            (store.data['routines'] as Map)['$day'] = copyJson(
                              t,
                            )..['rest'] = false;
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
        );
      },
    ),
  );
}
