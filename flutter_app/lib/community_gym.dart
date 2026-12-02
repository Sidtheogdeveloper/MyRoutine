import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cloud_records.dart';
import 'cloud_service.dart';
import 'community_api.dart';
import 'community_comments.dart';
import 'community_style.dart';
import 'models.dart';
import 'planning.dart';
import 'store.dart';
import 'theme.dart';

class CommunityGym extends StatelessWidget {
  const CommunityGym({
    required this.action,
    required this.state,
    required this.subject,
    required this.store,
    required this.reload,
    required this.startWorkout,
    super.key,
  });

  final CommunityAction action;
  final Json state;
  final String subject;
  final RoutineStore store;
  final Future<void> Function() reload;
  final Future<void> Function(String, List<Json>) startWorkout;

  Future<void> _application(BuildContext context, [Json? gym]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _GymApplication(action: action, gym: gym),
      ),
    );
    if (saved == true && context.mounted) await reload();
  }

  Future<void> _join(BuildContext context) async {
    final code = await _prompt(
      context,
      'Join a gym',
      'Invitation code',
      'Preview',
      max: 36,
    );
    if (code == null || !context.mounted) return;
    if (!RegExp(
      r'^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$',
      caseSensitive: false,
    ).hasMatch(code)) {
      message(context, 'Paste the full invitation code from your gym.');
      return;
    }

    try {
      final preview = await action('invite_preview', {'code': code});
      if (!context.mounted) return;
      final trainer = preview['role'] == 'trainer';
      final agreed = await confirm(
        context,
        'Join ${preview['gym']}?',
        trainer
            ? 'You will join as a trainer. You can view eligible workout summaries and update routines for members the owner assigns to you.'
            : 'You will join as a member. Assigned trainers can see workout summaries from your join date and any earlier workouts you choose to share. They can update your gym routine. Leaving ends their access.',
        action: trainer ? 'Join as trainer' : 'Agree and join',
      );
      if (!agreed || !context.mounted) return;
      await action('join_gym', {'code': code, 'accepted': true});
      if (context.mounted) await reload();
    } catch (error) {
      if (context.mounted) message(context, _problem(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final gyms = rows(state['gyms']);
    final notices = rows(state['notifications']);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (state['profile'] != null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => _join(context),
                icon: const Icon(Icons.group_add_outlined),
                label: const Text('Join with code'),
              ),
              OutlinedButton.icon(
                onPressed: () => _application(context),
                icon: const Icon(Icons.storefront_outlined),
                label: const Text('Register a gym'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (gyms.isEmpty)
            const CommunitySurface(
              child: ListTile(
                leading: CommunityIconTile(Icons.fitness_center_outlined),
                title: Text('Your gyms will appear here'),
                subtitle: Text(
                  'Ask your gym for an invitation, or register a gym you own.',
                ),
              ),
            ),
        ],
        for (final gym in gyms)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: CommunitySurface(
              child: ListTile(
                leading: CommunityIconTile(
                  gym['status'] == 'approved'
                      ? Icons.verified_outlined
                      : Icons.storefront_outlined,
                ),
                title: Text(
                  '${gym['name']}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  [
                    '${gym['location']}',
                    if (gym['status'] == 'approved')
                      (gym['owner'] == true
                          ? 'Verified owner'
                          : 'Verified gym · ${gym['role']}')
                    else if (gym['status'] == 'pending')
                      'Ownership review pending'
                    else if (gym['status'] == 'rejected')
                      'Application declined · tap to resubmit'
                    else
                      'Gym suspended',
                    if ('${gym['review_note'] ?? ''}'.isNotEmpty)
                      '${gym['review_note']}',
                  ].join('\n'),
                ),
                trailing:
                    gym['status'] == 'approved' || gym['status'] == 'rejected'
                    ? const Icon(Icons.chevron_right)
                    : null,
                onTap: gym['status'] == 'approved'
                    ? () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                _GymDetail(gym: gym, community: this),
                          ),
                        );
                        if (context.mounted) await reload();
                      }
                    : gym['status'] == 'rejected'
                    ? () => _application(context, gym)
                    : null,
              ),
            ),
          ),
        if (state['reviewer'] == true)
          CommunitySurface(
            child: ListTile(
              leading: const CommunityIconTile(
                Icons.admin_panel_settings_outlined,
              ),
              title: const Text('Review dashboard'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => _ReviewQueue(action: action)),
              ),
            ),
          ),
        if (notices.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            'Updates',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          for (final notice in notices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.notifications_none),
              title: Text('${notice['body']}'),
              subtitle: Text(_date(notice['at'])),
            ),
        ],
      ],
    );
  }
}

class _GymApplication extends StatefulWidget {
  const _GymApplication({required this.action, this.gym});

  final CommunityAction action;
  final Json? gym;

  @override
  State<_GymApplication> createState() => _GymApplicationState();
}

class _GymApplicationState extends State<_GymApplication> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.gym?['name'] as String?,
  );
  late final _location = TextEditingController(
    text: widget.gym?['location'] as String?,
  );
  late final _contact = TextEditingController(
    text: widget.gym?['contact'] as String?,
  );
  final _proof = TextEditingController();
  String? _document;
  String? _fileName;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    _contact.dispose();
    _proof.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg'],
      );
      if (file == null || !mounted) return;
      if ((await file.length() ?? 0) > 2000000) {
        if (mounted) message(context, 'Choose an image under 2 MB.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 2000000) {
        message(context, 'Choose an image under 2 MB.');
        return;
      }
      setState(() {
        _fileName = file.name;
        _document = base64Encode(bytes);
      });
    } catch (error) {
      if (mounted) message(context, 'Could not open this image.');
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await widget.action('apply_gym', {
        if (widget.gym != null) 'gym': widget.gym!['id'],
        'name': _name.text.trim(),
        'location': _location.text.trim(),
        'contact': _contact.text.trim(),
        'proof': _proof.text.trim(),
        'document': _document,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.gym == null ? 'Register a gym' : 'Resubmit gym application',
      ),
    ),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'MyRoutine reviews ownership before your gym can invite trainers and members. Provide a public gym contact and evidence the reviewer can verify.',
          ),
          const SizedBox(height: 14),
          _field(_name, 'Gym name', 100),
          _field(_location, 'Location', 150),
          _field(_contact, 'Public gym contact', 200),
          _field(_proof, 'Ownership evidence or public link', 1500, lines: 4),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.attach_file),
            label: Text(_fileName ?? 'Attach ownership evidence · optional'),
          ),
          if (_document != null)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _document = null;
                      _fileName = null;
                    }),
              child: const Text('Remove attachment'),
            ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Submitting…' : 'Submit for review'),
          ),
        ],
      ),
    ),
  );
}

class _GymDetail extends StatefulWidget {
  const _GymDetail({required this.gym, required this.community});

  final Json gym;
  final CommunityGym community;

  @override
  State<_GymDetail> createState() => _GymDetailState();
}

class _GymDetailState extends State<_GymDetail> {
  bool _busy = false;
  Json get _gym => widget.gym;
  CommunityGym get _community => widget.community;
  bool get _owner => _gym['owner'] == true;
  late Future<Json> _roster = _call('gym_members');

  void _reloadRoster() {
    setState(() {
      _roster = _call('gym_members');
    });
  }

  Future<Json> _call(String action, [Json data = const {}]) =>
      _community.action(action, {'gym': _gym['id'], ...data});

  Future<void> _change(String action, [Json data = const {}]) async {
    setState(() => _busy = true);
    try {
      await _call(action, data);
      if (!mounted) return;
      if (action == 'leave_gym') {
        await _saveGymRoutine(
          _community.store,
          _community.subject,
          '${_gym['id']}',
          null,
        );
        if (mounted) Navigator.pop(context);
      } else {
        _reloadRoster();
      }
    } catch (error) {
      if (mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _invite(String role) async {
    setState(() => _busy = true);
    try {
      final result = await _call('gym_invite', {'role': role});
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('Invite a $role'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Share this one-time code with the person you want to invite.',
              ),
              const SizedBox(height: 12),
              SelectableText('${result['code']}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: '${result['code']}'),
                );
                if (dialog.mounted) Navigator.pop(dialog);
                if (mounted) message(context, 'Invitation copied');
              },
              child: const Text('Copy code'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assign(
    Json member,
    List<Json> trainers,
    List<Json> assignments,
  ) async {
    final assigned = assignments
        .where((a) => a['member'] == member['id'])
        .map((a) => a['trainer'])
        .toSet();
    final selected = await showDialog<Json>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text('Trainers for ${member['name']}'),
        children: [
          for (final trainer in trainers)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, trainer),
              child: Text(
                '${assigned.contains(trainer['id']) ? 'Unassign' : 'Assign'} ${trainer['name']}',
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final remove = assigned.contains(selected['id']);
    if (!remove &&
        !await confirm(
          context,
          'Assign ${selected['name']}?',
          'This trainer can see eligible workout summaries and update the gym routine for ${member['name']}.',
          action: 'Assign trainer',
        )) {
      return;
    }
    if (mounted) {
      await _change('assign_trainer', {
        'member': member['id'],
        'trainer': selected['id'],
        'remove': remove,
      });
    }
  }

  void _coach(Json member, {required bool own}) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _Coaching(
          gym: _gym,
          member: member,
          community: _community,
          own: own,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('${_gym['name']}'),
      actions: [
        IconButton(
          onPressed: _busy ? null : _reloadRoster,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh roster',
        ),
      ],
    ),
    body: FutureBuilder<Json>(
      future: _roster,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _loadError(snapshot.error!, _reloadRoster);
        }
        final members = rows(snapshot.data?['members']);
        final assignments = rows(snapshot.data?['assignments']);
        final trainers = members
            .where((member) => member['role'] == 'trainer')
            .toList();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${_gym['location']} · Verified gym',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 14),
            if (_owner)
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _invite('member'),
                    icon: const Icon(Icons.person_add_alt_1),
                    label: const Text('Invite member'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _invite('trainer'),
                    child: const Text('Invite trainer'),
                  ),
                ],
              ),
            if (_gym['role'] == 'member')
              Card(
                child: ListTile(
                  title: const Text('My workout history and routine'),
                  leading: const Icon(Icons.assignment_outlined),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _coach({'id': _community.subject}, own: true),
                ),
              ),
            const SizedBox(height: 12),
            Text(
              _owner
                  ? 'Roster'
                  : _gym['role'] == 'trainer'
                  ? 'Assigned members'
                  : 'My trainers',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final member in members.where(
              (member) => member['id'] != _community.subject,
            ))
              Card(
                child: ListTile(
                  title: Text('${member['name']}'),
                  subtitle: Text('${member['role']} · @${member['handle']}'),
                  onTap: !_owner && _gym['role'] == 'trainer'
                      ? () => _coach(member, own: false)
                      : null,
                  trailing: _owner
                      ? PopupMenuButton<String>(
                          enabled: !_busy,
                          tooltip: 'Manage ${member['name']}',
                          onSelected: (action) async {
                            if (action == 'assign') {
                              await _assign(member, trainers, assignments);
                            } else if (await confirm(
                                  context,
                                  'Remove ${member['name']}?',
                                  'Their gym access and coaching assignments will end.',
                                  action: 'Remove',
                                ) &&
                                mounted) {
                              await _change('remove_member', {
                                'member': member['id'],
                              });
                            }
                          },
                          itemBuilder: (_) => [
                            if (member['role'] == 'member' &&
                                trainers.isNotEmpty)
                              const PopupMenuItem(
                                value: 'assign',
                                child: Text('Manage trainers'),
                              ),
                            const PopupMenuItem(
                              value: 'remove',
                              child: Text('Remove from gym'),
                            ),
                          ],
                        )
                      : _gym['role'] == 'trainer'
                      ? const Icon(Icons.chevron_right)
                      : null,
                ),
              ),
            if (!members.any((member) => member['id'] != _community.subject))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _owner
                      ? 'Invite members and trainers to build your roster.'
                      : _gym['role'] == 'trainer'
                      ? 'The gym owner will assign members here.'
                      : 'The gym owner will assign your trainer here.',
                ),
              ),
            if (!_owner)
              TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        if (await confirm(
                              context,
                              'Leave ${_gym['name']}?',
                              'Your gym coaching access will end. Your personal workouts will stay in MyRoutine.',
                              action: 'Leave gym',
                            ) &&
                            mounted) {
                          await _change('leave_gym');
                        }
                      },
                child: const Text('Leave gym'),
              ),
          ],
        );
      },
    ),
  );
}

class _Coaching extends StatefulWidget {
  const _Coaching({
    required this.gym,
    required this.member,
    required this.community,
    required this.own,
  });

  final Json gym;
  final Json member;
  final CommunityGym community;
  final bool own;

  @override
  State<_Coaching> createState() => _CoachingState();
}

class _CoachingState extends State<_Coaching> {
  List<Json> _workouts = [];
  List<Json> _revisions = [];
  Set<String>? _shared;
  bool _busy = false;
  bool _more = false;
  String? _error;

  Future<Json> _call(String action, [Json data = const {}]) =>
      widget.community.action(action, {
        'gym': widget.gym['id'],
        'member': widget.member['id'],
        ...data,
      });

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _call(
          'history',
          append
              ? {
                  'before_ms': _workouts.last['date'],
                  'before_id': _workouts.last['id'],
                }
              : const {},
        ),
        if (!append) _call('routine_history'),
      ]);
      if (!mounted) return;
      final workouts = rows(results.first['workouts']);
      setState(() {
        _workouts = [if (append) ..._workouts, ...workouts];
        _more = workouts.length == 60;
        if (!append) {
          _revisions = rows(results[1]['revisions']);
          _shared = (results.first['shared'] as List?)
              ?.whereType<String>()
              .toSet();
        }
      });
      if (widget.own && !append) {
        final latest = _revisions.firstOrNull;
        try {
          await _saveGymRoutine(
            widget.community.store,
            widget.community.subject,
            '${widget.gym['id']}',
            latest == null ? null : {...latest, 'gymName': widget.gym['name']},
          );
        } catch (_) {
          if (mounted) {
            message(
              context,
              'The routine is available online. Could not save an offline copy.',
            );
          }
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _problem(error);
          if (!append) {
            _workouts = [];
            _revisions = [];
            _more = false;
            _shared = null;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    final joined = _timestamp(widget.gym['joined_at']);
    final candidates = widget.community.store.workouts
        .where(
          (w) =>
              joined != null &&
              integer(w['date']) < joined.millisecondsSinceEpoch,
        )
        .toList();
    final knownShared =
        _shared ??
        _workouts
            .where(
              (w) =>
                  joined != null &&
                  integer(w['date']) < joined.millisecondsSinceEpoch,
            )
            .map((w) => '${w['id']}')
            .toSet();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _HistorySharing(
          candidates: candidates,
          shared: knownShared,
          reliable: _shared != null,
          change: (data) => _call('share_workout', data),
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _edit() async {
    final latest = _revisions.firstOrNull;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _GymRoutineEditor(
          store: widget.community.store,
          latest: latest,
          save: (data) => _call('update_routine', {
            ...data,
            'base_revision': latest?['id'],
          }),
        ),
      ),
    );
    if (saved == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.own ? 'My gym coaching' : '${widget.member['name']}'),
      actions: [
        IconButton(
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh coaching',
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_error!),
          ),
        if (_error == null || _workouts.isNotEmpty) ...[
          Text('Gym routine', style: Theme.of(context).textTheme.titleLarge),
          if (_revisions.isEmpty && !_busy)
            const Text('No routine has been published.'),
          for (final (index, revision) in _revisions.indexed)
            Card(
              child: ExpansionTile(
                initiallyExpanded: index == 0,
                title: Text('${revision['title']}'),
                subtitle: Text(
                  '${index == 0 ? 'Current · ' : ''}${revision['editor_name']} · ${_date(revision['created_at'])}',
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                children: [
                  for (final entry in rows(revision['entries']))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${entry['name']}'),
                      subtitle: Text(
                        rows(entry['sets'])
                            .map(
                              (set) => setDescription(
                                entry,
                                set,
                                widget.community.store.weight,
                              ),
                            )
                            .join('  ·  '),
                      ),
                    ),
                  if (index == 0 && widget.own)
                    FilledButton.icon(
                      onPressed: () => widget.community.startWorkout(
                        '${revision['title']}',
                        rows(revision['entries']),
                      ),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Start workout'),
                    ),
                ],
              ),
            ),
          if (!widget.own)
            OutlinedButton.icon(
              onPressed: _busy ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
              label: Text(
                _revisions.isEmpty
                    ? 'Create gym routine'
                    : 'Update gym routine',
              ),
            ),
          const SizedBox(height: 18),
          Text(
            widget.own ? 'Shared workout history' : 'Workout history',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (widget.own) ...[
            const Text('Your assigned trainers can see these summaries.'),
            OutlinedButton(
              onPressed: _busy ? null : _share,
              child: const Text('Manage earlier workouts'),
            ),
          ],
          if (_workouts.isEmpty && !_busy)
            const Text('No workouts available yet.'),
          for (final workout in _workouts)
            Card(
              child: ExpansionTile(
                title: Text('${workout['name'] ?? 'Workout'}'),
                subtitle: Text(
                  [
                    dateLabel(integer(workout['date'])),
                    durationLabel(integer(workout['duration'])),
                    if (workout['distance_meters'] case final num meters)
                      '${(meters / 1000).toStringAsFixed(2)} km',
                  ].join(' · '),
                ),
                children: [
                  for (final entry in rows(workout['entries']))
                    ListTile(
                      dense: true,
                      title: Text('${entry['name']}'),
                      subtitle: Text(
                        rows(entry['sets'])
                            .map(
                              (set) => integer(set['seconds']) > 0
                                  ? durationLabel(integer(set['seconds']))
                                  : '${widget.community.store.weight(number(set['weight']))} × ${integer(set['reps'])}',
                            )
                            .join('  ·  '),
                      ),
                    ),
                ],
              ),
            ),
          if (_more)
            TextButton(
              onPressed: _busy ? null : () => _load(append: true),
              child: const Text('Load earlier workouts'),
            ),
        ],
      ],
    ),
  );
}

class _HistorySharing extends StatefulWidget {
  const _HistorySharing({
    required this.candidates,
    required this.shared,
    required this.reliable,
    required this.change,
  });

  final List<Json> candidates;
  final Set<String> shared;
  final bool reliable;
  final Future<Json> Function(Json) change;

  @override
  State<_HistorySharing> createState() => _HistorySharingState();
}

class _HistorySharingState extends State<_HistorySharing> {
  late final _shared = Set<String>.of(widget.shared);
  String? _busy;

  Future<void> _change(String id, bool remove) async {
    if (!remove &&
        !await confirm(
          context,
          'Share this workout?',
          'The workout summary will become available to your assigned trainers at this gym.',
          action: 'Share workout',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = id);
    try {
      await widget.change({'record': id, 'remove': remove});
      if (!mounted) return;
      setState(() {
        if (remove) {
          _shared.remove(id);
        } else {
          _shared.add(id);
        }
      });
      message(context, remove ? 'Sharing ended' : 'Workout shared');
    } catch (error) {
      if (mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Earlier workout sharing')),
    body: ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: widget.candidates.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Text(
            widget.candidates.isEmpty
                ? 'There are no workouts saved on this phone from before you joined this gym.'
                : 'Choose which workouts from before you joined are visible to your assigned trainers. Sync workouts before sharing.',
          );
        }
        final workout = widget.candidates[index - 1];
        final id = 'workout:${workout['id'] ?? syncHash(workout)}';
        final shared = _shared.contains(id);
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${workout['name']}'),
          subtitle: Text(dateLabel(integer(workout['date']))),
          trailing: _busy == id
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : widget.reliable || shared
              ? TextButton(
                  onPressed: _busy == null ? () => _change(id, shared) : null,
                  child: Text(shared ? 'Stop sharing' : 'Share'),
                )
              : PopupMenuButton<bool>(
                  enabled: _busy == null,
                  onSelected: (remove) => _change(id, remove),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: false, child: Text('Share')),
                    PopupMenuItem(value: true, child: Text('Stop sharing')),
                  ],
                ),
        );
      },
    ),
  );
}

class _GymRoutineEditor extends StatefulWidget {
  const _GymRoutineEditor({
    required this.store,
    required this.latest,
    required this.save,
  });

  final RoutineStore store;
  final Json? latest;
  final Future<Json> Function(Json) save;

  @override
  State<_GymRoutineEditor> createState() => _GymRoutineEditorState();
}

class _GymRoutineEditorState extends State<_GymRoutineEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(
    text: widget.latest?['title'] as String? ?? 'Gym routine',
  );
  late final _entries = rows(widget.latest?['entries']).map(copyJson).toList();
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Json _set(Json entry) {
    final previous = rows(entry['sets']).lastOrNull;
    return {
      ...newSet(reps: ['Timed', 'Cardio'].contains(loggingMode(entry)) ? 0 : 8),
      ...?previous,
      'complete': false,
    };
  }

  Future<void> _add() async {
    final exercise = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => LibraryScreen(store: widget.store, picking: true),
      ),
    );
    if (exercise == null || !mounted) return;
    final entry = {
      ...exercise,
      'bodyweight': 70.0,
      'restSeconds': 90,
      'repMin': 8,
      'repMax': 12,
      'increment': 2.5,
      'sets': <Json>[],
    };
    entry['sets'] = List.generate(3, (_) => _set(entry));
    setState(() => _entries.add(entry));
  }

  Future<void> _publish() async {
    if (!_form.currentState!.validate()) return;
    try {
      if (_entries.isEmpty) {
        throw const FormatException('Add at least one exercise.');
      }
      validateEntries(_entries);
    } catch (error) {
      message(context, _problem(error));
      return;
    }
    if (!await confirm(
          context,
          'Publish this gym routine?',
          'The member will receive the update and can still view previous versions.',
          action: 'Publish routine',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.save({'title': _title.text.trim(), 'entries': _entries});
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit gym routine')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field(_title, 'Routine title', 100),
          for (final (index, entry) in _entries.indexed)
            Card(
              key: ObjectKey(entry),
              child: ExpansionTile(
                title: Text('${entry['name']}'),
                subtitle: Text(
                  '${rows(entry['sets']).length} sets · ${loggingMode(entry)}',
                ),
                childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                children: [
                  DropdownButtonFormField<String>(
                    key: ValueKey(loggingMode(entry)),
                    initialValue: loggingMode(entry),
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Logging mode',
                    ),
                    items: [
                      for (final mode in loggingModes)
                        DropdownMenuItem(value: mode, child: Text(mode)),
                    ],
                    onChanged: _busy
                        ? null
                        : (mode) => setState(() {
                            entry['mode'] = mode;
                            for (final set in rows(entry['sets'])) {
                              if (mode == 'Timed' || mode == 'Cardio') {
                                set['reps'] = 0;
                              } else if (integer(set['reps']) == 0) {
                                set['reps'] = 8;
                              }
                            }
                          }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue:
                        [
                          30,
                          60,
                          90,
                          120,
                          180,
                          300,
                        ].contains(entry['restSeconds'])
                        ? integer(entry['restSeconds'])
                        : 90,
                    decoration: const InputDecoration(
                      labelText: 'Rest after set',
                    ),
                    items: [
                      for (final seconds in [30, 60, 90, 120, 180, 300])
                        DropdownMenuItem(
                          value: seconds,
                          child: Text('$seconds seconds'),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (seconds) => entry['restSeconds'] = seconds,
                  ),
                  for (final (i, set) in rows(entry['sets']).indexed)
                    _editSet(entry, set, i),
                  Wrap(
                    spacing: 2,
                    children: [
                      TextButton.icon(
                        onPressed: _busy || rows(entry['sets']).length >= 20
                            ? null
                            : () => setState(
                                () => (entry['sets'] as List).add(_set(entry)),
                              ),
                        icon: const Icon(Icons.add),
                        label: const Text('Add set'),
                      ),
                      IconButton(
                        onPressed: _busy || index == 0
                            ? null
                            : () => setState(
                                () => _entries.insert(
                                  index - 1,
                                  _entries.removeAt(index),
                                ),
                              ),
                        tooltip: 'Move exercise up',
                        icon: const Icon(Icons.arrow_upward),
                      ),
                      IconButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _entries.removeAt(index)),
                        tooltip: 'Remove exercise',
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          OutlinedButton.icon(
            onPressed: _busy || _entries.length == 40 ? null : _add,
            icon: const Icon(Icons.add),
            label: const Text('Add exercise'),
          ),
          FilledButton(
            onPressed: _busy ? null : _publish,
            child: Text(_busy ? 'Publishing…' : 'Publish routine'),
          ),
        ],
      ),
    ),
  );

  Widget _editSet(Json entry, Json set, int index) {
    final mode = loggingMode(entry);
    final timed = mode == 'Timed' || mode == 'Cardio';
    return Padding(
      key: ObjectKey(set),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Text('${index + 1}'),
          const SizedBox(width: 8),
          Expanded(
            child: _number(
              set,
              timed ? 'seconds' : 'reps',
              timed ? 'Seconds' : 'Reps',
              maximum: timed ? 86400 : 1000,
              decimal: false,
              minimum: timed ? 0 : 1,
            ),
          ),
          if (mode != 'Timed') ...[
            const SizedBox(width: 8),
            Expanded(
              child: switch (mode) {
                'Cardio' => _number(
                  set,
                  'distance',
                  'Distance (km)',
                  maximum: 1000,
                ),
                'Assisted' => _number(
                  set,
                  'assistance',
                  'Assist (${widget.store.unit})',
                  maximum: widget.store.displayWeight(1000),
                  load: true,
                ),
                _ => _number(
                  set,
                  'weight',
                  'Load (${widget.store.unit})',
                  maximum: widget.store.displayWeight(1000),
                  load: true,
                ),
              },
            ),
          ],
          IconButton(
            onPressed: _busy || rows(entry['sets']).length == 1
                ? null
                : () => setState(() => (entry['sets'] as List).removeAt(index)),
            tooltip: 'Remove set ${index + 1}',
            icon: const Icon(Icons.remove_circle_outline),
          ),
        ],
      ),
    );
  }

  Widget _number(
    Json set,
    String key,
    String label, {
    required num maximum,
    num minimum = 0,
    bool decimal = true,
    bool load = false,
  }) {
    final value = number(set[key]);
    return TextFormField(
      key: ValueKey(key),
      enabled: !_busy,
      initialValue: decimal
          ? '${load ? widget.store.displayWeight(value) : value}'
          : '${value.toInt()}',
      decoration: InputDecoration(labelText: label),
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      validator: (input) {
        final value = decimal
            ? double.tryParse(input ?? '')
            : int.tryParse(input ?? '');
        return value == null ||
                !value.isFinite ||
                value < minimum ||
                value > maximum
            ? 'Invalid value'
            : null;
      },
      onChanged: (input) {
        final value = decimal ? double.tryParse(input) : int.tryParse(input);
        if (value != null && value.isFinite) {
          set[key] = load ? widget.store.storedWeight(value.toDouble()) : value;
        }
      },
    );
  }
}

DateTime? _timestamp(Object? value) => DateTime.tryParse('$value')?.toLocal();

String _date(Object? value) {
  final time = _timestamp(value);
  return time == null ? '' : dateLabel(time.millisecondsSinceEpoch);
}

String _problem(Object error) =>
    error is FormatException ? error.message : cloudError(error);

Widget _loadError(Object error, VoidCallback retry) => Center(
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(_problem(error), textAlign: TextAlign.center),
      TextButton(onPressed: retry, child: const Text('Try again')),
    ],
  ),
);

Widget _field(
  TextEditingController controller,
  String label,
  int limit, {
  int lines = 1,
}) => TextFormField(
  controller: controller,
  decoration: InputDecoration(labelText: label),
  maxLength: limit,
  maxLines: lines,
  validator: (value) => value?.trim().isNotEmpty == true ? null : 'Required',
);

Future<String?> _prompt(
  BuildContext context,
  String title,
  String label,
  String action, {
  int max = 100,
}) {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextField(
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        maxLength: max,
        onChanged: (input) => value = input,
        onSubmitted: (input) {
          if (input.trim().isNotEmpty) Navigator.pop(dialog, input.trim());
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (value.trim().isNotEmpty) Navigator.pop(dialog, value.trim());
          },
          child: Text(action),
        ),
      ],
    ),
  );
}

const _cacheKey = 'communityGymRoutines';

Json _gymRoutines(RoutineStore store, String subject) => {
  ...?(store.data[_cacheKey] as Json?)?[subject] as Json?,
};

Future<void> _writeGymCache(RoutineStore store, String subject, Json routines) {
  final cache = {...?store.data[_cacheKey] as Json?};
  if (routines.isEmpty) {
    cache.remove(subject);
  } else {
    cache[subject] = routines;
  }
  store.data[_cacheKey] = cache;
  return store.save();
}

Future<void> _saveGymRoutine(
  RoutineStore store,
  String subject,
  String gym,
  Json? routine,
) async {
  final routines = _gymRoutines(store, subject);
  if (routine == null) {
    if (routines.remove(gym) == null) return;
  } else {
    if (routines[gym]?['id'] == routine['id']) return;
    routines[gym] = routine;
  }
  await _writeGymCache(store, subject, routines);
}

class GymRoutineTile extends StatefulWidget {
  const GymRoutineTile({
    required this.action,
    required this.subject,
    required this.store,
    required this.startWorkout,
    required this.online,
    super.key,
  });

  final CommunityAction action;
  final String subject;
  final RoutineStore store;
  final Future<void> Function(String, List<Json>) startWorkout;
  final bool online;

  @override
  State<GymRoutineTile> createState() => _GymRoutineTileState();
}

class _GymRoutineTileState extends State<GymRoutineTile> {
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.online) unawaited(_refresh());
  }

  @override
  void didUpdateWidget(GymRoutineTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.online && !oldWidget.online) unawaited(_refresh());
  }

  Future<void> _refresh({bool manual = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final state = await widget.action('state');
      if (!mounted) return;
      final gyms = rows(state['gyms'])
          .where(
            (gym) => gym['status'] == 'approved' && gym['role'] == 'member',
          )
          .toList();
      final routines = _gymRoutines(widget.store, widget.subject);
      final previousCount = routines.length;
      final ids = gyms.map((gym) => gym['id']).toSet();
      routines.removeWhere((id, _) => !ids.contains(id));
      if (routines.length != previousCount) {
        await _writeGymCache(widget.store, widget.subject, routines);
      }
      for (final gym in gyms) {
        final data = await widget.action('routine_history', {
          'gym': gym['id'],
          'member': widget.subject,
        });
        if (!mounted) return;
        final revision = rows(data['revisions']).firstOrNull;
        await _saveGymRoutine(
          widget.store,
          widget.subject,
          '${gym['id']}',
          revision == null ? null : {...revision, 'gymName': gym['name']},
        );
      }
    } catch (error) {
      if (manual && mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final routines = _gymRoutines(
      widget.store,
      widget.subject,
    ).values.whereType<Json>();
    if (routines.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final routine in routines)
          Card(
            child: ListTile(
              leading: const Icon(Icons.assignment_outlined),
              title: Text('${routine['title']}'),
              subtitle: Text(
                '${routine['gymName']} · ${widget.online ? 'Gym routine' : 'Saved on this phone'}',
              ),
              onTap: () => widget.startWorkout(
                '${routine['title']}',
                rows(routine['entries']),
              ),
              trailing: widget.online
                  ? IconButton(
                      onPressed: _loading ? null : () => _refresh(manual: true),
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Refresh gym routine',
                    )
                  : const Icon(Icons.offline_bolt_outlined),
            ),
          ),
      ],
    );
  }
}

class _ReviewQueue extends StatefulWidget {
  const _ReviewQueue({required this.action});
  final CommunityAction action;

  @override
  State<_ReviewQueue> createState() => _ReviewQueueState();
}

class _ReviewQueueState extends State<_ReviewQueue> {
  late Future<Json> _queue = widget.action('review_queue');
  bool _busy = false;

  void _reload() {
    setState(() {
      _queue = widget.action('review_queue');
    });
  }

  Future<void> _image(
    String action,
    Json data,
    String key,
    String title,
  ) async {
    try {
      final file = (await widget.action(action, data))[key] as String?;
      if (file == null || !mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: InteractiveViewer(child: Image.memory(base64Decode(file))),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) message(context, _problem(error));
    }
  }

  Future<void> _change(String action, Json data) async {
    setState(() => _busy = true);
    try {
      await widget.action(action, data);
      if (mounted) _reload();
    } catch (error) {
      if (mounted) message(context, _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewGym(Json gym, String status) async {
    String? note;
    if (status == 'approved') {
      if (await confirm(
        context,
        'Verify ${gym['name']}?',
        'Confirm you independently checked the gym’s public contact and verified the applicant’s authority to manage it.',
        action: 'Verify gym',
      )) {
        note = '';
      }
    } else {
      note = await _prompt(
        context,
        status == 'rejected' ? 'Decline application' : 'Suspend gym',
        'Reason shared with the gym owner',
        'Submit',
        max: 1000,
      );
    }
    if (note == null || !mounted) return;
    await _change('review_gym', {
      'gym': gym['id'],
      'status': status,
      'note': note,
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Review dashboard'),
      actions: [
        IconButton(
          onPressed: _busy ? null : _reload,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh reviews',
        ),
      ],
    ),
    body: FutureBuilder<Json>(
      future: _queue,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text(_problem(snapshot.error!)));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final gyms = rows(snapshot.data!['gyms']);
        final reports = rows(snapshot.data!['reports']);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              leading: const Icon(Icons.comment_outlined),
              title: const Text('Comment reports'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openThreadReports(context, widget.action),
            ),
            Text(
              'Gym ownership',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final gym in gyms)
              Card(
                key: ValueKey(gym['id']),
                child: ExpansionTile(
                  title: Text('${gym['name']}'),
                  subtitle: Text('${gym['location']} · ${gym['status']}'),
                  childrenPadding: const EdgeInsets.all(16),
                  children: [
                    SelectableText(
                      'Public contact: ${gym['contact']}\n\nEvidence: ${gym['proof']}',
                    ),
                    if (gym['has_document'] == true)
                      TextButton(
                        onPressed: () => _image(
                          'review_document',
                          {'gym': gym['id']},
                          'document',
                          'Private ownership evidence',
                        ),
                        child: const Text('View evidence'),
                      ),
                    if (gym['status'] == 'pending')
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _reviewGym(gym, 'approved'),
                            child: const Text('Verify'),
                          ),
                          OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () => _reviewGym(gym, 'rejected'),
                            child: const Text('Decline'),
                          ),
                        ],
                      )
                    else
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _reviewGym(gym, 'suspended'),
                        child: const Text('Suspend gym'),
                      ),
                  ],
                ),
              ),
            if (gyms.isEmpty) const Text('No gym applications.'),
            const SizedBox(height: 20),
            Text(
              'Community reports',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (reports.isEmpty) const Text('No open reports.'),
            for (final report in reports)
              Card(
                key: ValueKey(report['id']),
                child: ExpansionTile(
                  title: Text(
                    report['handle'] == null
                        ? 'Reported post'
                        : '@${report['handle']}',
                  ),
                  subtitle: Text('${report['reason']}'),
                  childrenPadding: const EdgeInsets.all(16),
                  children: [
                    if (report['caption'] != null)
                      SelectableText('${report['caption']}'),
                    if (report['milestone'] != null)
                      SelectableText('${report['milestone']}'),
                    if (report['has_photo'] == true)
                      TextButton(
                        onPressed: () => _image(
                          'report_photo',
                          {'post': report['post']},
                          'photo',
                          'Reported photo',
                        ),
                        child: const Text('View photo'),
                      ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _change('review_report', {
                                  'report': report['id'],
                                  'decision': 'dismiss',
                                }),
                          child: const Text('Dismiss'),
                        ),
                        FilledButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  if (await confirm(
                                        context,
                                        report['reported_profile'] == null
                                            ? 'Remove reported post?'
                                            : 'Suspend social profile?',
                                        report['reported_profile'] == null
                                            ? 'The reported post will be removed from Community.'
                                            : 'Their posts and profile will be hidden from other users.',
                                        action:
                                            report['reported_profile'] == null
                                            ? 'Remove'
                                            : 'Suspend',
                                      ) &&
                                      mounted) {
                                    await _change('review_report', {
                                      'report': report['id'],
                                      'decision': 'remove',
                                    });
                                  }
                                },
                          child: Text(
                            report['reported_profile'] == null
                                ? 'Remove'
                                : 'Suspend',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}
