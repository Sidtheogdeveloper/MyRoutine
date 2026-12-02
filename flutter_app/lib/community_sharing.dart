import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_service.dart';
import 'community_api.dart';
import 'models.dart';
import 'ranked_search.dart';
import 'store.dart';
import 'theme.dart';

String? templateAttributionLabel(Json template) {
  final value = template['attribution'] ?? template['communityAttribution'];
  if (value is! Map) {
    final creator = template['communityCreatorHandle'];
    return creator is String && creator.isNotEmpty
        ? 'Saved from @$creator'
        : null;
  }
  final handle = value['handle'];
  if (handle is String && handle.isNotEmpty) return 'Adapted from @$handle';
  return value['adapted'] == true ? 'Adapted from a shared workout' : null;
}

Future<bool> shareWorkoutTemplate(
  BuildContext context, {
  required CommunityAction action,
  required RoutineStore store,
  Json? template,
  Json? recipient,
  bool publish = false,
  bool privateProfile = false,
}) async {
  if (!publish && recipient != null) {
    // Recheck by stable identity: the profile may have changed since opening it.
    try {
      final response = await action('search_template_recipients', {
        'query': '${recipient['handle']}'.replaceFirst(RegExp(r'^@+'), ''),
      });
      if (!context.mounted) return false;
      final matches = rows(response['people'])
          .where((person) => person['id'] == recipient!['id']);
      final current = matches.firstOrNull;
      final guidance = current == null
          ? 'This person is no longer available to receive workouts. Try searching for them again.'
          : _recipientGuidance(current);
      if (guidance != null) {
        message(context, guidance);
        return false;
      }
      recipient = current;
    } catch (error) {
      if (context.mounted) message(context, cloudError(error));
      return false;
    }
  }
  final choices = [
    ...rows(store.data['templates']),
    for (var day = 1; day <= 7; day++)
      if (store.routine(day) case final routine?)
        if (rows(routine['entries']).isNotEmpty) routine,
  ];
  var search = RankedSearch('');
  template ??= await showDialog<Json>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final matches = searchWorkoutTemplates(choices, search, store.catalog);
        return SimpleDialog(
          title: const Text('Choose a workout'),
          children: [
            if (choices.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Workout, muscle or equipment',
                  ),
                  onChanged: (value) =>
                      update(() => search = RankedSearch(value)),
                ),
              ),
            if (choices.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'Create a weekly routine or workout template in Train first.',
                ),
              ),
            if (choices.isNotEmpty && matches.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('No matching workouts.'),
              ),
            for (final choice in matches)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, choice),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.fitness_center_outlined),
                  title: Text('${choice['name']}'),
                  subtitle: Text('${rows(choice['entries']).length} exercises'),
                ),
              ),
          ],
        );
      },
    ),
  );
  if (template == null || !context.mounted) return false;
  if (!publish && recipient == null) {
    recipient = await showDialog<Json>(
      context: context,
      builder: (_) => _RecipientPicker(action: action),
    );
  }
  if ((!publish && recipient == null) || !context.mounted) return false;

  final title = '${template['name']}';
  final entries = rows(template['entries']);
  final audience = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(publish ? 'Post $title?' : 'Send $title?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            publish
                ? 'People who can see the post can save a copy to their workout templates.'
                : '@${recipient!['handle']} will receive a copy in Shared with me.',
          ),
          if (templateAttributionLabel(template!) case final label?) ...[
            const SizedBox(height: 12),
            Text(label),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (publish && !privateProfile)
          TextButton(
            onPressed: () => Navigator.pop(context, 'public'),
            child: const Text('Post to Community'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, 'followers'),
          child: Text(publish ? 'Post to followers' : 'Send workout'),
        ),
      ],
    ),
  );
  if (audience == null || !context.mounted) return false;
  try {
    await action(publish ? 'publish_template' : 'send_template', {
      'title': title,
      'entries': entries.map(_shareableEntry).toList(),
      if (template['communityShareId'] case final String source)
        'source_template': source,
      if (publish) 'audience': audience,
      if (!publish) 'recipient': recipient!['id'],
    });
    if (context.mounted) {
      message(context, publish ? 'Workout posted' : 'Workout sent');
    }
    return true;
  } catch (error) {
    if (context.mounted) message(context, cloudError(error));
    return false;
  }
}

Json _shareableEntry(Json entry) => {
  for (final field in [
    'id',
    'name',
    'muscle',
    'equipment',
    'type',
    'difficulty',
    'superset',
    'unilateral',
    'repMin',
    'repMax',
    'increment',
    'restSeconds',
  ])
    if (entry[field] case final Object value) field: value,
  'mode': loggingMode(entry),
  'sets': [
    for (final set in rows(entry['sets']))
      {
        for (final field in [
          'weight',
          'reps',
          'type',
          'rpe',
          'assistance',
          'seconds',
          'distance',
        ])
          if (set[field] case final Object value) field: value,
        'reps': integer(set['reps']),
      },
  ],
};

Future<void> previewSharedTemplate(
  BuildContext context,
  CommunityAction action,
  RoutineStore store,
  String id,
) async {
  try {
    final shared = await action('open_template', {'template': id});
    if (!context.mounted) return;
    final entries = rows(shared['entries']);
    final title = shared['title'] as String;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (templateAttributionLabel(shared) case final label?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(label),
                  ),
                for (final entry in entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${entry['name']}'),
                    subtitle: Text(
                      rows(entry['sets'])
                          .map(
                            (set) => setDescription(entry, set, store.weight),
                          )
                          .join(' · '),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save to templates'),
          ),
        ],
      ),
    );
    if (save != true || !context.mounted) return;
    if (rows(store.data['templates'])
        .any((template) => template['communityShareId'] == id)) {
      message(context, 'Already in your workout templates');
      return;
    }
    final localEntries = store.prepare(entries);
    for (final entry in localEntries) {
      final match = store.catalog
          .where(
            (exercise) =>
                exercise['name'] == entry['name'] &&
                loggingMode(exercise) == loggingMode(entry),
          )
          .firstOrNull;
      if (match != null) {
        entry['id'] = match['id'];
      } else {
        // Keep imported custom movements out of the built-in and local catalog ID ranges.
        final identity = '${entry['name']}:${loggingMode(entry)}';
        entry['id'] =
            -identity.codeUnits.fold(
              1,
              (hash, unit) => (31 * hash + unit) & 0x3fffffff,
            ) -
            1;
      }
    }
    await store.saveTemplate({
      'name': title,
      'entries': localEntries,
      'communityShareId': id,
      if (shared['attribution'] case final Map attribution)
        'communityAttribution': Map<String, dynamic>.from(attribution),
      if (shared['sender_handle'] case final String handle)
        'communityCreatorHandle': handle,
    });
    if (context.mounted) message(context, 'Saved to your workout templates');
  } catch (error) {
    if (context.mounted) message(context, cloudError(error));
  }
}

Future<void> showTemplateInbox(
  BuildContext context,
  CommunityAction action,
  RoutineStore store,
) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => _TemplateInbox(action: action, store: store),
  ),
);

class _TemplateInbox extends StatefulWidget {
  const _TemplateInbox({required this.action, required this.store});
  final CommunityAction action;
  final RoutineStore store;

  @override
  State<_TemplateInbox> createState() => _TemplateInboxState();
}

class _TemplateInboxState extends State<_TemplateInbox> {
  late Future<Json> _items = widget.action('template_inbox');
  RankedSearch _search = RankedSearch('');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Shared with me')),
    body: FutureBuilder<Json>(
      future: _items,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() {
                _items = widget.action('template_inbox');
              }),
              child: const Text('Could not load shared workouts. Retry'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = rows(snapshot.data!['templates']);
        if (items.isEmpty) {
          return const Center(
            child: Text('Workouts people send you will appear here.'),
          );
        }
        final matching =
            [
              for (final (index, item) in items.indexed)
                (
                  index: index,
                  item: item,
                  score: _search.score(
                    '${item['title']}',
                    '${item['sender_name']} ${item['sender_handle']} ${item['search_details'] ?? ''}',
                  ),
                ),
            ].where((item) => item.score > 0).toList()..sort((a, b) {
              final rank = b.score.compareTo(a.score);
              return rank == 0 ? a.index.compareTo(b.index) : rank;
            });
        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Search shared workouts',
                ),
                onChanged: (value) =>
                    setState(() => _search = RankedSearch(value)),
              ),
            ),
            if (matching.isEmpty)
              const Center(child: Text('No matching workouts.')),
            for (final result in matching)
              ListTile(
                leading: const Icon(Icons.fitness_center_outlined),
                title: Text('${result.item['title']}'),
                subtitle: Text(
                  'From @${result.item['sender_handle']} · ${result.item['exercises']} exercises',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => previewSharedTemplate(
                  context,
                  widget.action,
                  widget.store,
                  result.item['id'] as String,
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _RecipientPicker extends StatefulWidget {
  const _RecipientPicker({required this.action});
  final CommunityAction action;

  @override
  State<_RecipientPicker> createState() => _RecipientPickerState();
}

class _RecipientPickerState extends State<_RecipientPicker> {
  String _query = '';
  Timer? _debounce;
  int _generation = 0;
  bool _loading = false, _searched = false;
  List<Json> _people = [];
  String? _error;

  String get _term => _query.trim().replaceFirst(RegExp(r'^@+'), '');

  void _changed(String query) {
    _query = query;
    _debounce?.cancel();
    final generation = ++_generation;
    final term = _term;
    setState(() {
      _people = [];
      _error = null;
      _searched = false;
      _loading = term.length >= 2;
    });
    if (term.length >= 2) {
      _debounce = Timer(
        const Duration(milliseconds: 300),
        () => _search(term, generation),
      );
    }
  }

  void _submit() {
    _debounce?.cancel();
    final generation = ++_generation;
    if (_term.length < 2) return;
    setState(() {
      _people = [];
      _error = null;
      _loading = true;
    });
    _search(_term, generation);
  }

  Future<void> _search(String term, int generation) async {
    try {
      final response = await widget.action('search_template_recipients', {
        'query': term,
      });
      if (!mounted || generation != _generation) return;
      final people = rows(response['people']);
      setState(() => _people = people);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = cloudError(error));
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _searched = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Send workout to'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _changed,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Name or handle',
              suffixIcon: IconButton(
                onPressed: _submit,
                icon: const Icon(Icons.search),
                tooltip: 'Search people',
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_term.length < 2)
            const Text('Enter at least two letters of a name or handle.')
          else
            SizedBox(
              height: 220,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          TextButton(
                            onPressed: _submit,
                            child: const Text('Retry search'),
                          ),
                        ],
                      ),
                    )
                  : _searched && _people.isEmpty
                  ? const Center(child: Text('No matching people.'))
                  : ListView(
                      children: [
                        for (final person in _people)
                          ListTile(
                            title: Text('${person['name']}'),
                            subtitle: Text(
                              [
                                '@${person['handle']}',
                                ?_recipientGuidance(person),
                              ].join('\n'),
                            ),
                            enabled: person['can_receive'] != false,
                            trailing: person['can_receive'] == false
                                ? const Icon(Icons.lock_outline, size: 18)
                                : const Icon(Icons.chevron_right),
                            onTap: person['can_receive'] == false
                                ? null
                                : () => Navigator.pop(context, person),
                          ),
                      ],
                    ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}

String? _recipientGuidance(Json person) {
  if (person['can_receive'] != false) return null;
  return switch (person['reason']) {
    'follow_pending' =>
      'Waiting for this person to approve your follow request.',
    'follow_required' =>
      'Follow this private account and wait for approval before sending.',
    _ => 'This person cannot receive a workout from you right now.',
  };
}
