import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'cloud_service.dart';
import 'community_api.dart';
import 'community_style.dart';
import 'models.dart';
import 'theme.dart';

class CommunityChallenges extends StatelessWidget {
  const CommunityChallenges({
    required this.action,
    required this.state,
    required this.subject,
    required this.reload,
    super.key,
  });

  final CommunityAction action;
  final Json state;
  final String subject;
  final Future<void> Function() reload;

  Future<void> _open(BuildContext context, Json challenge) async {
    await openCommunityChallenge(context, action, challenge, subject);
    if (context.mounted) await reload();
  }

  @override
  Widget build(BuildContext context) {
    final challenges = rows(state['challenges']);
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Create challenge'),
            onPressed: () async {
              final created = await showDialog<Json>(
                context: context,
                builder: (_) => _NewChallenge(
                  action: action,
                  gyms: rows(state['challenge_gyms']),
                ),
              );
              if (created == null || !context.mounted) return;
              await _open(context, created);
            },
          ),
          const SizedBox(height: 12),
          if (challenges.isEmpty)
            const CommunitySurface(
              child: ListTile(
                leading: CommunityIconTile(Icons.emoji_events_outlined),
                title: Text('Start a challenge and invite friends to join.'),
              ),
            ),
          for (final challenge in challenges)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: CommunitySurface(
                child: ListTile(
                  onTap: () => _open(context, challenge),
                  leading: CommunityIconTile(
                    _ChallengeMetric.of(challenge).icon,
                  ),
                  title: Text(
                    challenge['title'] as String,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(_challengeSubtitle(context, challenge)),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> openCommunityChallenge(
  BuildContext context,
  CommunityAction action,
  Json challenge,
  String subject,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _ChallengeMetric.of(challenge) == _ChallengeMetric.plank
        ? _ChallengeDetail(
            action: action,
            challenge: challenge,
            subject: subject,
          )
        : _ActivityChallengeDetail(
            action: action,
            challenge: challenge,
            subject: subject,
          ),
  ),
);

String _challengeSubtitle(BuildContext context, Json challenge) {
  final now = DateTime.now();
  final start = _date(challenge['starts_at']);
  final end = _date(challenge['ends_at']);
  final status = !now.isBefore(end)
      ? 'Ended'
      : now.isBefore(start)
      ? 'Starts ${_when(context, start)}'
      : 'In progress';
  return [
    _ChallengeMetric.of(challenge).label,
    if (challenge['gym_name'] case final String gym) gym,
    status,
  ].join(' · ');
}

enum _ChallengeMetric {
  plank('plank', 'Plank hold', Icons.timer_outlined),
  workoutDays('workout_days', 'Weekly consistency', Icons.event_available),
  runningDistance('running_distance', 'Running distance', Icons.directions_run),
  teamWorkouts('team_workouts', 'Team workout goal', Icons.groups_outlined);

  const _ChallengeMetric(this.value, this.label, this.icon);

  final String value;
  final String label;
  final IconData icon;

  static _ChallengeMetric of(Json challenge) => values.firstWhere(
    (metric) => metric.value == challenge['metric'],
    orElse: () => plank,
  );

  String get scoring => switch (this) {
    plank => 'The longest timed plank wins.',
    workoutDays =>
      'Earn one point for each 24-hour period with a completed workout.',
    runningDistance => 'Add up the distance from your synced running sessions.',
    teamWorkouts => 'Every completed workout counts toward a shared target.',
  };

  String scoreLabel(num score) => switch (this) {
    workoutDays => '${score.toInt()} ${score == 1 ? 'day' : 'days'}',
    runningDistance => '${(score / 1000).toStringAsFixed(2)} km',
    _ => '${score.toInt()} ${score == 1 ? 'workout' : 'workouts'}',
  };
}

DateTime _date(Object? value) => DateTime.parse(value as String).toLocal();

String _when(BuildContext context, DateTime value) {
  final local = MaterialLocalizations.of(context);
  return '${local.formatFullDate(value)}, ${local.formatTimeOfDay(TimeOfDay.fromDateTime(value))}';
}

String _message(Object error) {
  if (error is PostgrestException && error.code?.startsWith('PT') == true) {
    return error.message;
  }
  return cloudError(error);
}

class _NewChallenge extends StatefulWidget {
  const _NewChallenge({required this.action, required this.gyms});

  final CommunityAction action;
  final List<Json> gyms;

  @override
  State<_NewChallenge> createState() => _NewChallengeState();
}

class _NewChallengeState extends State<_NewChallenge> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _friends = TextEditingController();
  final _target = TextEditingController(text: '20');
  _ChallengeMetric _metric = _ChallengeMetric.plank;
  String _gym = '';
  late DateTime _start = _roundToMinute(
    DateTime.now().add(const Duration(minutes: 10)),
  );
  late DateTime _end = _start.add(const Duration(days: 1));
  bool _busy = false;
  String? _error;

  DateTime _roundToMinute(DateTime date) =>
      DateTime(date.year, date.month, date.day, date.hour, date.minute);

  List<String> _handles() => _friends.text
      .split(',')
      .map(
        (value) => value.trim().toLowerCase().replaceFirst(RegExp(r'^@'), ''),
      )
      .where((value) => value.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _pickTime({required bool start}) async {
    final now = _roundToMinute(DateTime.now());
    final first = start ? now : _start;
    final previous = start ? _start : _end;
    final last = start
        ? now.add(const Duration(days: 365))
        : _start.add(const Duration(days: 30));
    final day = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDate: previous.isBefore(first) ? first : previous,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(previous),
    );
    if (time == null || !mounted) return;
    final chosen = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (start) {
        _start = chosen;
        if (_metric == _ChallengeMetric.workoutDays) {
          _end = chosen.add(const Duration(days: 7));
        } else if (!_end.isAfter(chosen) ||
            _end.isAfter(chosen.add(const Duration(days: 30)))) {
          _end = chosen.add(const Duration(days: 1));
        }
      } else {
        _end = chosen;
      }
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    if (!_start.isAfter(DateTime.now()) ||
        !_end.isAfter(_start) ||
        _end.isAfter(_start.add(const Duration(days: 30)))) {
      setState(
        () => _error =
            'Choose a future start and a deadline within 30 days of it.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final challenge = <String, dynamic>{
      'title': _title.text.trim(),
      'starts_at': _start.toUtc().toIso8601String(),
      'ends_at': _end.toUtc().toIso8601String(),
      'metric': _metric.value,
      if (_gym.isNotEmpty) 'gym': _gym,
      if (_metric == _ChallengeMetric.teamWorkouts)
        'target': int.parse(_target.text.trim()),
    };
    try {
      final result = await widget.action(
        _metric == _ChallengeMetric.plank
            ? 'create_challenge'
            : 'create_activity_challenge',
        {...challenge, if (_gym.isEmpty) 'handles': _handles()},
      );
      if (mounted) {
        Navigator.of(context).pop({...challenge, 'id': result['id']});
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _friends.dispose();
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New challenge'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<_ChallengeMetric>(
            initialValue: _metric,
            decoration: const InputDecoration(labelText: 'Challenge type'),
            items: [
              for (final metric in _ChallengeMetric.values)
                DropdownMenuItem(value: metric, child: Text(metric.label)),
            ],
            onChanged: _busy
                ? null
                : (metric) {
                    if (metric == null) return;
                    setState(() {
                      _metric = metric;
                      if (metric == _ChallengeMetric.plank) _gym = '';
                      if (metric == _ChallengeMetric.workoutDays) {
                        _end = _start.add(const Duration(days: 7));
                      }
                      _error = null;
                    });
                  },
          ),
          const SizedBox(height: 8),
          Text(_metric.scoring),
          const SizedBox(height: 12),
          TextFormField(
            controller: _title,
            enabled: !_busy,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Challenge name'),
            validator: (value) =>
                value == null || value.trim().isEmpty ? 'Enter a name.' : null,
          ),
          if (_metric != _ChallengeMetric.plank && widget.gyms.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: _gym,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Audience'),
              items: [
                const DropdownMenuItem(value: '', child: Text('Friends')),
                for (final gym in widget.gyms)
                  DropdownMenuItem(
                    value: gym['id'] as String,
                    child: Text(
                      gym['name'] as String,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (gym) => setState(() {
                      _gym = gym ?? '';
                      _error = null;
                    }),
            ),
          if (_gym.isEmpty)
            TextFormField(
              controller: _friends,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Friend handles',
                hintText: '@alex, @jamie',
                helperText: 'Invite up to 20 people who follow you back.',
                helperMaxLines: 2,
              ),
              validator: (_) {
                final handles = _handles();
                if (handles.isEmpty || handles.length > 20) {
                  return 'Enter between 1 and 20 friend handles.';
                }
                if (handles.any(
                  (handle) => !RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(handle),
                )) {
                  return 'Separate valid handles with commas.';
                }
                return null;
              },
            ),
          if (_metric == _ChallengeMetric.teamWorkouts)
            TextFormField(
              controller: _target,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Team workout target',
              ),
              validator: (value) {
                final target = int.tryParse(value?.trim() ?? '');
                return target == null || target < 1 || target > 100000
                    ? 'Enter a target from 1 to 100000.'
                    : null;
              },
            ),
          if (_metric != _ChallengeMetric.plank)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Creating a challenge shares your score with participants.',
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _pickTime(start: true),
            child: Text('Starts ${_when(context, _start)}'),
          ),
          OutlinedButton(
            onPressed: _busy || _metric == _ChallengeMetric.workoutDays
                ? null
                : () => _pickTime(start: false),
            child: Text('Ends ${_when(context, _end)}'),
          ),
          if (_error case final error?)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: Text(
          _busy
              ? 'Creating…'
              : _gym.isEmpty
              ? 'Create and invite'
              : 'Create for gym',
        ),
      ),
    ],
  );
}

class _ActivityChallengeDetail extends StatefulWidget {
  const _ActivityChallengeDetail({
    required this.action,
    required this.challenge,
    required this.subject,
  });

  final CommunityAction action;
  final Json challenge;
  final String subject;

  @override
  State<_ActivityChallengeDetail> createState() =>
      _ActivityChallengeDetailState();
}

class _ActivityChallengeDetailState extends State<_ActivityChallengeDetail> {
  Json? _status;
  bool _busy = false;
  String? _error;

  Json get _challenge => (_status?['challenge'] as Json?) ?? widget.challenge;
  _ChallengeMetric get _metric => _ChallengeMetric.of(_challenge);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => _update();

  Future<void> _update([String? action, bool close = false]) async {
    if (_busy || !mounted) return;
    final parameters = {'challenge': widget.challenge['id']};
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (action != null) await widget.action(action, parameters);
      if (close) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      final status = await widget.action('challenge_status', parameters);
      if (mounted) setState(() => _status = status);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave this challenge?'),
        content: const Text('Your score will be removed from the results.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Stay in challenge'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Leave challenge'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _update('leave_activity_challenge', true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accepted = _status?['accepted'] == true;
    final closed = _status?['closed'] == true;
    final invited = _status?['invited'] == true;
    final starts = _date(_challenge['starts_at']);
    final ends = _date(_challenge['ends_at']);
    final serverNow = _status == null ? null : _date(_status!['server_now']);
    final canJoin =
        !accepted && serverNow != null && serverNow.isBefore(starts);
    final status = closed
        ? 'Ended'
        : (serverNow ?? DateTime.now()).isBefore(starts)
        ? 'Upcoming'
        : 'In progress';
    final isTeam = _metric == _ChallengeMetric.teamWorkouts;
    final participants = rows(_status?['participants']);
    final teamScore = number(_status?['team_score']);
    final target = number(_challenge['target']);

    return Scaffold(
      appBar: AppBar(
        title: Text(_challenge['title'] as String),
        actions: [
          IconButton(
            tooltip: 'Refresh challenge',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(_metric.icon, color: theme.colorScheme.primary),
                  const SizedBox(height: 8),
                  Text(_metric.label, style: theme.textTheme.titleLarge),
                  Text(
                    [
                      if (_challenge['gym_name'] case final String gym) gym,
                      status,
                    ].join(' · '),
                  ),
                  const SizedBox(height: 12),
                  Text(_metric.scoring),
                  const SizedBox(height: 8),
                  Text('Starts ${_when(context, starts)}'),
                  Text('Ends ${_when(context, ends)}'),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error case final message?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  message,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (canJoin) ...[
              const SizedBox(height: 12),
              const Text(
                'Join to share your score with the other participants.',
              ),
              FilledButton(
                onPressed: _busy ? null : () => _update('accept_challenge'),
                child: Text(invited ? 'Accept challenge' : 'Join challenge'),
              ),
              if (invited)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _update('decline_challenge', true),
                  child: const Text('Decline invitation'),
                ),
            ],
            if (!accepted && !canJoin && _status != null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('Joining closed when the challenge started.'),
              ),
            if (accepted) ...[
              const SizedBox(height: 16),
              if (isTeam && target > 0) ...[
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${teamScore.toInt()} / ${target.toInt()} workouts',
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: (teamScore / target).clamp(0.0, 1.0).toDouble(),
                      ),
                      if (teamScore >= target)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('Team goal reached'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Text(
                isTeam
                    ? 'Contributions'
                    : closed
                    ? 'Results'
                    : 'Leaderboard',
                style: theme.textTheme.titleLarge,
              ),
              const Text('Eligible sessions count after cloud sync.'),
              for (final person in participants)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: switch (person['rank']) {
                    final num rank => CircleAvatar(
                      child: Text('${rank.toInt()}'),
                    ),
                    _ => const Icon(Icons.person_outline),
                  },
                  title: Text(person['name'] as String),
                  subtitle: Text('@${person['handle']}'),
                  trailing: Text(
                    person['accepted'] == true
                        ? _metric.scoreLabel(number(person['score']))
                        : 'Invited',
                  ),
                ),
              if (_challenge['host'] != widget.subject)
                TextButton(
                  onPressed: _busy ? null : _leave,
                  child: const Text('Leave challenge'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChallengeDetail extends StatefulWidget {
  const _ChallengeDetail({
    required this.action,
    required this.challenge,
    required this.subject,
  });

  final CommunityAction action;
  final Json challenge;
  final String subject;

  @override
  State<_ChallengeDetail> createState() => _ChallengeDetailState();
}

class _ChallengeDetailState extends State<_ChallengeDetail>
    with WidgetsBindingObserver {
  final _stopwatch = Stopwatch();
  final _offset = Stopwatch();
  Json? _status;
  DateTime? _serverTime;
  Timer? _ticker, _poll;
  String? _localAttempt, _error;
  int? _pendingScore;
  bool _practice = false;
  bool _busy = false;
  bool _foreground = true;
  bool _allowPop = false;
  bool _leaving = false;

  String get _id => widget.challenge['id'] as String;
  Json get _challenge => (_status?['challenge'] as Json?) ?? widget.challenge;
  DateTime get _now => _serverTime?.add(_offset.elapsed) ?? DateTime.now();
  DateTime get _starts => _date(_challenge['starts_at']);
  DateTime get _ends => _date(_challenge['ends_at']);
  bool get _closed => _status?['closed'] == true;
  bool get _accepted => _status?['accepted'] == true;
  bool get _finished => _status?['finished'] == true;
  String? get _serverAttempt => _status?['attempt'] as String?;
  bool get _hasLocalScore => _localAttempt != null;
  bool get _started => !_now.isBefore(_starts);
  bool get _expired => !_now.isBefore(_ends);
  bool get _host => _challenge['host'] == widget.subject;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted &&
          _foreground &&
          (_stopwatch.isRunning ||
              (!_closed &&
                  (_now.difference(_starts).abs().inSeconds < 2 ||
                      _now.difference(_ends).abs().inSeconds < 2)))) {
        setState(() {});
      }
    });
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_foreground && !_stopwatch.isRunning && !_hasLocalScore && !_closed) {
        _refresh();
      }
    });
  }

  Future<void> _wake(bool enabled) async {
    try {
      await WakelockPlus.toggle(enable: enabled);
    } catch (_) {
      // Timing remains available on platforms without wakelock support.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      if (!_hasLocalScore) _refresh();
      return;
    }
    if (state == AppLifecycleState.inactive) return;
    _foreground = false;
    if (_stopwatch.isRunning) {
      _stopwatch.stop();
      unawaited(_wake(false));
      setState(() {
        if (!_practice) {
          _localAttempt = null;
          _error = 'The timer was interrupted. Discard the attempt before starting again.';
        }
        _practice = false;
        _stopwatch.reset();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _poll?.cancel();
    if (_stopwatch.isRunning) unawaited(_wake(false));
    super.dispose();
  }

  Future<Json> _call(String action, [Json? data]) =>
      widget.action(action, {'challenge': _id, ...?data});

  Future<void> _refresh() => _run(_load);

  Future<void> _load() async {
    final result = await _call('challenge_status');
    if (!mounted) return;
    _status = result;
    _serverTime = _date(result['server_now']);
    _offset
      ..reset()
      ..start();
    if (_hasLocalScore &&
        (_closed || _finished || _serverAttempt != _localAttempt)) {
      _clearAttempt();
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) _error = _message(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearAttempt() {
    _localAttempt = null;
    _pendingScore = null;
    _stopwatch
      ..stop()
      ..reset();
    unawaited(_wake(false));
  }

  void _startPractice() {
    setState(() {
      _practice = true;
      _stopwatch
        ..reset()
        ..start();
    });
    unawaited(_wake(true));
  }

  void _stopPractice() {
    setState(_stopwatch.stop);
    unawaited(_wake(false));
  }

  Future<void> _startScored() => _run(() async {
    final result = await _call('start_attempt');
    if (!mounted) return;
    final attempt = result['attempt'] as String;
    _status?['attempt'] = attempt;
    if (!_foreground) {
      _error = 'The timer was interrupted. Discard the attempt before starting again.';
      return;
    }
    _practice = false;
    _localAttempt = attempt;
    _stopwatch
      ..reset()
      ..start();
    unawaited(_wake(true));
  });

  Future<void> _finish() async {
    final attempt = _localAttempt;
    if (_busy || attempt == null) return;
    final score = _pendingScore ?? _stopwatch.elapsedMilliseconds;
    if (score < 1000) {
      setState(
        () => _error = 'Hold for at least one second to record a score.',
      );
      return;
    }
    _stopwatch.stop();
    unawaited(_wake(false));
    await _run(() async {
      _pendingScore = score;
      try {
        await _call('finish_attempt', {
          'attempt': attempt,
          'milliseconds': score,
        });
      } catch (error) {
        // A lost response can follow a successful commit. Preserve the measurement
        // when the attempt is still open and the network recovers.
        try {
          await _load();
          if (_finished || _closed) return;
        } catch (_) {
          // Show the original submission failure so the member can retry.
        }
        rethrow;
      }
      if (!mounted) return;
      _clearAttempt();
      _status?['attempt'] = null;
      _status?['finished'] = true;
      await _load();
    });
  }

  Future<void> _discard({bool leave = false}) async {
    final attempt = _localAttempt ?? _serverAttempt;
    if (attempt == null || _busy) return;
    _stopwatch.stop();
    unawaited(_wake(false));
    await _run(() async {
      if (_pendingScore == null) _localAttempt = null;
      try {
        await _call('cancel_attempt', {'attempt': attempt});
      } on PostgrestException catch (error) {
        if (error.code != 'PT409') rethrow;
        await _load();
        if (!_closed && !_finished && _serverAttempt == attempt) rethrow;
      }
      if (!mounted) return;
      _clearAttempt();
      _status?['attempt'] = null;
      if (leave) {
        setState(() => _allowPop = true);
        Navigator.of(context).pop();
      } else {
        await _load();
      }
    });
  }

  Future<void> _back() async {
    if (_busy || _leaving || !_hasLocalScore) return;
    _leaving = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard this attempt?'),
          content: const Text(
            'Leaving discards this time. You can start a new attempt while the challenge is open.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep attempt'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard and leave'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) await _discard(leave: true);
    } finally {
      _leaving = false;
    }
  }

  String _clock(int milliseconds, {bool showMilliseconds = false}) {
    final seconds = milliseconds ~/ 1000;
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    final rest = (seconds % 60).toString().padLeft(2, '0');
    final fraction = milliseconds % 1000;
    final decimals = showMilliseconds
        ? fraction.toString().padLeft(3, '0')
        : (fraction ~/ 100).toString();
    return '$minutes:$rest.$decimals';
  }

  Widget _timerControls() {
    if (_hasLocalScore) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _clock(_pendingScore ?? _stopwatch.elapsedMilliseconds),
            style: Theme.of(context).textTheme.displaySmall,
          ),
          FilledButton(
            onPressed: _busy ? null : _finish,
            child: Text(
              _pendingScore == null ? 'Finish and submit' : 'Retry submission',
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => _discard(),
            child: const Text('Discard attempt'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_practice)
          Text(
            'Practice ${_clock(_stopwatch.elapsedMilliseconds)}',
            style: Theme.of(context).textTheme.displaySmall,
          ),
        if (_practice && _stopwatch.isRunning)
          OutlinedButton(
            onPressed: _stopPractice,
            child: const Text('Stop practice'),
          )
        else
          OutlinedButton(
            onPressed: _busy ? null : _startPractice,
            child: const Text('Practice plank'),
          ),
        if (_accepted && _started && !_expired && !_closed && !_finished)
          if (_serverAttempt != null)
            TextButton(
              onPressed: _busy || _stopwatch.isRunning
                  ? null
                  : () => _discard(),
              child: const Text('Discard interrupted attempt'),
            )
          else
            FilledButton.icon(
              onPressed: _busy || _stopwatch.isRunning ? null : _startScored,
              icon: const Icon(Icons.timer_outlined),
              label: const Text('Start scored attempt'),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final participants = rows(_status?['participants']);
    return PopScope<void>(
      canPop: !_hasLocalScore || _allowPop,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_allowPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_challenge['title'] as String),
          actions: [
            IconButton(
              tooltip: 'Refresh challenge',
              icon: const Icon(Icons.refresh),
              onPressed: _busy ? null : _refresh,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Plank', style: Theme.of(context).textTheme.headlineSmall),
            Text('Starts ${_when(context, _starts)}'),
            Text('Ends ${_when(context, _ends)}'),
            if (_busy) const LinearProgressIndicator(),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_status != null) ...[
              const SizedBox(height: 16),
              if (!_host && !_started && !_closed)
                if (_accepted)
                  const Text('Invitation accepted')
                else
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                await _call('accept_challenge');
                                await _load();
                              }),
                        child: const Text('Accept challenge'),
                      ),
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                await _call('decline_challenge');
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              }),
                        child: const Text('Decline'),
                      ),
                    ],
                  ),
              if (_finished && !_closed) const Text('Your score is submitted.'),
              if (!_closed && _expired)
                TextButton(
                  onPressed: _busy ? null : _refresh,
                  child: const Text('Check final results'),
                ),
              if (!_closed && _accepted)
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!_finished && !_hasLocalScore)
                        const Text(
                          'You get one scored hold. Keep the app open while the timer runs.',
                        ),
                      _timerControls(),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                _closed ? 'Final leaderboard' : 'Participants',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (!_closed)
                const Text(
                  'Scores appear after everyone finishes or the challenge ends.',
                ),
              for (final person in participants)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _closed && person['rank'] != null
                      ? CircleAvatar(child: Text('#${person['rank']}'))
                      : const Icon(Icons.person_outline),
                  title: Text(person['name'] as String),
                  subtitle: Text('@${person['handle']}'),
                  trailing: Text(
                    _closed
                        ? person['score_ms'] is int
                              ? _clock(
                                  person['score_ms'] as int,
                                  showMilliseconds: true,
                                )
                              : 'Did not finish'
                        : person['finished'] == true
                        ? 'Finished'
                        : person['accepted'] == true
                        ? 'Joined'
                        : 'Invited',
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
