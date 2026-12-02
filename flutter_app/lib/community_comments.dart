import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_service.dart';
import 'community_api.dart';
import 'community_style.dart';
import 'models.dart';
import 'theme.dart';

Future<void> openPostThread(
  BuildContext context,
  CommunityAction action,
  Json post, {
  String? focus,
  String? root,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) =>
        _PostThread(action: action, post: post, root: root, focus: focus),
  ),
);

Future<void> openThreadNotifications(
  BuildContext context,
  CommunityAction action,
) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => _ThreadInbox(action: action)));

Future<void> openFollowRequests(BuildContext context, CommunityAction action) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _FollowRequests(action: action)),
    );

Future<void> openThreadReports(BuildContext context, CommunityAction action) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _ThreadReports(action: action)),
    );

const _pageSize = 30;
final _mentionPattern = RegExp(
  r'(^|[^a-zA-Z0-9_@])(@[a-zA-Z0-9_]{3,24})(?![a-zA-Z0-9_])',
);

Map<String, Object?> _pageArguments(List<Json> items, bool append) => {
  if (append && items.isNotEmpty) ...{
    'before_at': items.last['created_at'],
    'before_id': items.last['id'],
  },
};

class _PostThread extends StatefulWidget {
  const _PostThread({
    required this.action,
    required this.post,
    this.root,
    this.parent,
    this.focus,
    this.focusComposer = false,
  });

  final CommunityAction action;
  final Json post;
  final String? root;
  final Json? parent;
  final String? focus;
  final bool focusComposer;

  @override
  State<_PostThread> createState() => _PostThreadState();
}

class _PostThreadState extends State<_PostThread> {
  final _text = TextEditingController();
  final _inputFocus = FocusNode();
  List<Json> _comments = const [];
  Json? _focused;
  Json? _reply;
  String? _error;
  bool? _muted;
  bool _loading = false;
  bool _sending = false;
  bool _changingMute = false;
  bool _hasMore = false;

  String get _post => widget.post['id'] as String;
  String? get _replyTo => _reply?['id'] as String? ?? widget.root;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.action('thread_list', {
        'post': _post,
        'root': ?widget.root,
        if (!append) 'focus': ?widget.focus,
        ..._pageArguments(_comments, append),
      });
      if (!mounted) return;
      final items = rows(page['comments']);
      setState(() {
        _muted = page['muted'] == true;
        if (!append) _focused = page['focus'] as Json?;
        _comments = [if (append) ..._comments, ...items];
        _hasMore = items.length == _pageSize;
      });
    } catch (error) {
      if (mounted) setState(() => _error = cloudError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _changeMute() async {
    final muted = _muted;
    if (muted == null || _changingMute) return;
    setState(() => _changingMute = true);
    try {
      final result = await widget.action('thread_mute', {
        'post': _post,
        'muted': !muted,
      });
      if (!mounted) return;
      setState(() => _muted = result['muted'] == true);
      message(
        context,
        !muted
            ? 'Thread notifications muted.'
            : 'Thread notifications unmuted.',
      );
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    } finally {
      if (mounted) setState(() => _changingMute = false);
    }
  }

  Future<void> _send() async {
    if (_sending || _muted == null) return;
    final body = _text.text.trim();
    if (body.isEmpty) return;
    setState(() => _sending = true);
    try {
      final result = await widget.action('thread_add', {
        'post': _post,
        'body': body,
        'reply_to': ?_replyTo,
      });
      if (!mounted) return;
      _text.clear();
      _inputFocus.unfocus();
      setState(() {
        _reply = null;
        final comment = result['comment'] as Json;
        _comments = [comment, ..._comments];
      });
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openReplies(Json comment, {required bool focusComposer}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _PostThread(
          action: widget.action,
          post: widget.post,
          root: comment['id'] as String,
          parent: comment,
          focusComposer: focusComposer,
        ),
      ),
    );
    if (mounted) await _load();
  }

  void _startReply(Json comment) {
    if (widget.root == null && comment['root'] == null) {
      unawaited(_openReplies(comment, focusComposer: true));
      return;
    }
    setState(() => _reply = comment);
    _inputFocus.requestFocus();
  }

  Future<void> _commentAction(String operation, Json comment) async {
    String? reason;
    if (operation == 'thread_delete') {
      final confirmed = await confirm(
        context,
        'Delete comment?',
        'Your comment will be removed.',
        action: 'Delete',
      );
      if (!confirmed || !mounted) return;
    } else {
      reason = await _reportReason(context);
      if (reason == null || !mounted) return;
    }
    try {
      await widget.action(operation, {
        'post': _post,
        'comment': comment['id'],
        'reason': ?reason,
      });
      if (!mounted) return;
      if (operation == 'thread_delete') {
        if (_reply?['id'] == comment['id']) setState(() => _reply = null);
        await _load();
      } else {
        message(context, 'Comment reported.');
      }
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final focused = _focused;
    final parent = widget.parent;
    final recipient = _reply?['handle'] ?? parent?['handle'];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.root == null ? 'Comments' : 'Replies'),
        titleTextStyle: communityTitleStyle(context),
        actions: [
          IconButton(
            tooltip: _muted == true ? 'Unmute thread' : 'Mute thread',
            onPressed: _muted == null || _changingMute ? null : _changeMute,
            icon: Icon(
              _muted == true
                  ? Icons.notifications_off
                  : Icons.notifications_none,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
                children: [
                  if (parent != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CommunitySurface(
                        emphasized: true,
                        child: _CommentTile(comment: parent),
                      ),
                    )
                  else if (widget.post['caption'] case final String caption
                      when caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: CommunitySurface(
                        child: ListTile(
                          leading: const CommunityIconTile(
                            Icons.chat_bubble_outline,
                          ),
                          title: Text(
                            caption,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  if (focused != null &&
                      !_comments.any((item) => item['id'] == focused['id']))
                    _tile(focused, emphasized: true),
                  for (final comment in _comments)
                    _tile(comment, emphasized: comment['id'] == focused?['id']),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error case final String error)
                    _RetryNotice(error: error, retry: _load)
                  else if (_comments.isEmpty && focused == null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        widget.root == null
                            ? 'No comments yet.'
                            : 'No replies yet.',
                      ),
                    ),
                  if (_hasMore && !_loading && _error == null)
                    TextButton(
                      onPressed: () => _load(append: true),
                      child: Text(
                        widget.root == null ? 'More comments' : 'More replies',
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_muted != null)
            Material(
              color: context.colors.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 12, 6),
                  child: Column(
                    children: [
                      if (recipient != null)
                        Row(
                          children: [
                            Expanded(child: Text('Replying to @$recipient')),
                            if (_reply != null)
                              IconButton(
                                tooltip: 'Clear reply target',
                                onPressed: () => setState(() => _reply = null),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              autofocus: widget.focusComposer,
                              enabled: !_sending,
                              controller: _text,
                              focusNode: _inputFocus,
                              minLines: 1,
                              maxLines: 4,
                              maxLength: 1000,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: _replyTo == null
                                    ? 'Add a comment'
                                    : 'Write a reply',
                                hintText: 'Use @handle to mention someone',
                              ),
                            ),
                          ),
                          IconButton.filled(
                            tooltip: _replyTo == null
                                ? 'Post comment'
                                : 'Post reply',
                            onPressed: _sending || _text.text.trim().isEmpty
                                ? null
                                : _send,
                            icon: const Icon(Icons.send),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tile(Json comment, {bool emphasized = false}) => Padding(
    key: ValueKey(comment['id']),
    padding: const EdgeInsets.only(bottom: 8),
    child: CommunitySurface(
      emphasized: emphasized,
      child: _CommentTile(
        comment: comment,
        onReply: comment['body'] == null ? null : () => _startReply(comment),
        onReplies: integer(comment['reply_count']) == 0
            ? null
            : () => _openReplies(comment, focusComposer: false),
        onAction: comment['body'] == null
            ? null
            : (operation) => _commentAction(operation, comment),
      ),
    ),
  );
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({
    required this.comment,
    this.onReply,
    this.onReplies,
    this.onAction,
  });

  final Json comment;
  final VoidCallback? onReply;
  final VoidCallback? onReplies;
  final ValueChanged<String>? onAction;

  @override
  Widget build(BuildContext context) {
    final body = comment['body'] as String?;
    final count = integer(comment['reply_count']);
    final target = comment['reply_to_handle'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (body != null) ...[
                  Text(
                    '@${comment['handle']}',
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                  if (target != null)
                    Text(
                      'Reply to @$target',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: _MentionText(body),
                  ),
                ] else
                  const Text('Comment removed'),
                if (onReply != null || onReplies != null)
                  Wrap(
                    children: [
                      if (onReply != null)
                        TextButton(
                          onPressed: onReply,
                          child: const Text('Reply'),
                        ),
                      if (onReplies != null)
                        TextButton(
                          onPressed: onReplies,
                          child: Text(
                            count == 1 ? 'View reply' : 'View $count replies',
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (onAction case final action?)
            PopupMenuButton<String>(
              tooltip: 'Comment options',
              onSelected: action,
              itemBuilder: (_) => [
                if (comment['own'] == true)
                  const PopupMenuItem(
                    value: 'thread_delete',
                    child: Text('Delete comment'),
                  )
                else
                  const PopupMenuItem(
                    value: 'thread_report',
                    child: Text('Report comment'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _MentionText extends StatelessWidget {
  const _MentionText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    var start = 0;
    final spans = <TextSpan>[];
    for (final match in _mentionPattern.allMatches(text)) {
      final mention = match.group(2)!;
      final offset = match.end - mention.length;
      spans.add(TextSpan(text: text.substring(start, offset)));
      spans.add(
        TextSpan(
          text: mention,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      start = match.end;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return Text.rich(TextSpan(children: spans));
  }
}

class _ThreadInbox extends StatefulWidget {
  const _ThreadInbox({required this.action});
  final CommunityAction action;

  @override
  State<_ThreadInbox> createState() => _ThreadInboxState();
}

class _ThreadInboxState extends State<_ThreadInbox> {
  List<Json> _items = const [];
  String? _error;
  bool _loading = false;
  bool _hasMore = false;
  String? _opening;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool append = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.action(
        'thread_notifications',
        _pageArguments(_items, append),
      );
      if (!mounted) return;
      final page = rows(result['notifications']);
      setState(() {
        _items = [if (append) ..._items, ...page];
        _hasMore = page.length == _pageSize;
      });
    } catch (error) {
      if (mounted) setState(() => _error = cloudError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Json item) async {
    if (_opening != null) return;
    final id = item['id'] as String;
    setState(() => _opening = id);
    try {
      final result = await widget.action('thread_notification_read', {
        'notification': id,
      });
      if (!mounted) return;
      final notification = result['notification'] as Json;
      await openPostThread(
        context,
        widget.action,
        {'id': notification['post'], 'caption': notification['caption']},
        focus: notification['comment'] as String,
        root: notification['root'] as String?,
      );
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        message(context, cloudError(error));
        await _load();
      }
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Community notifications'),
      titleTextStyle: communityTitleStyle(context),
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: CommunitySurface(
              child: ListTile(
                leading: const CommunityIconTile(Icons.person_add_outlined),
                title: const Text('Follow requests'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openFollowRequests(context, widget.action),
              ),
            ),
          ),
          for (final item in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CommunitySurface(
                emphasized: item['read_at'] == null,
                child: ListTile(
                  leading: CommunityIconTile(
                    item['kind'] == 'reply'
                        ? Icons.reply
                        : Icons.alternate_email,
                  ),
                  title: Text(
                    "@${item['handle']} ${item['kind'] == 'reply' ? 'replied to you' : 'mentioned you'}",
                    style: item['read_at'] == null
                        ? const TextStyle(fontWeight: FontWeight.bold)
                        : null,
                  ),
                  subtitle: Text(
                    item['preview'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: _opening == item['id']
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : item['read_at'] == null
                      ? const Badge(smallSize: 8)
                      : null,
                  onTap: _opening == null ? () => _open(item) : null,
                ),
              ),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error case final String error)
            _RetryNotice(error: error, retry: _load)
          else if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Replies and mentions will appear here.'),
            ),
          if (_hasMore && !_loading && _error == null)
            TextButton(
              onPressed: () => _load(append: true),
              child: const Text('More notifications'),
            ),
        ],
      ),
    ),
  );
}

class _FollowRequests extends StatefulWidget {
  const _FollowRequests({required this.action});

  final CommunityAction action;

  @override
  State<_FollowRequests> createState() => _FollowRequestsState();
}

class _FollowRequestsState extends State<_FollowRequests> {
  late Future<Json> _requests = widget.action('follow_requests');
  final _working = <String>{};

  Future<void> _refresh() async {
    final request = widget.action('follow_requests');
    setState(() => _requests = request);
    try {
      await request;
    } catch (_) {
      // The FutureBuilder shows the error and keeps retry available.
    }
  }

  Future<void> _respond(String id, bool approve) async {
    if (_working.contains(id)) return;
    setState(() => _working.add(id));
    try {
      await widget.action(approve ? 'approve_follow' : 'decline_follow', {
        'member': id,
      });
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    } finally {
      if (mounted) setState(() => _working.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Follow requests'),
      titleTextStyle: communityTitleStyle(context),
    ),
    body: FutureBuilder<Json>(
      future: _requests,
      builder: (context, snapshot) {
        final requests = rows(snapshot.data?['requests']);
        return RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(14),
            children: [
              if (snapshot.connectionState != ConnectionState.done)
                const Center(child: CircularProgressIndicator())
              else if (snapshot.hasError)
                _RetryNotice(
                  error: cloudError(snapshot.error!),
                  retry: _refresh,
                )
              else if (requests.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No pending follow requests.'),
                )
              else
                for (final person in requests)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: CommunitySurface(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ListTile(
                            leading: const CommunityIconTile(
                              Icons.person_outline,
                            ),
                            title: Text('${person['name']}'),
                            subtitle: Text('@${person['handle']}'),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              children: [
                                TextButton(
                                  onPressed: _working.contains(person['id'])
                                      ? null
                                      : () => _respond(
                                          person['id'] as String,
                                          false,
                                        ),
                                  child: const Text('Decline'),
                                ),
                                FilledButton(
                                  onPressed: _working.contains(person['id'])
                                      ? null
                                      : () => _respond(
                                          person['id'] as String,
                                          true,
                                        ),
                                  child: const Text('Approve'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    ),
  );
}

class _RetryNotice extends StatelessWidget {
  const _RetryNotice({required this.error, required this.retry});
  final String error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(padding: const EdgeInsets.all(12), child: Text(error)),
      TextButton(onPressed: retry, child: const Text('Retry')),
    ],
  );
}

Future<String?> _reportReason(BuildContext context) {
  var reason = '';
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Report comment'),
        content: TextField(
          autofocus: true,
          maxLength: 300,
          onChanged: (value) => setState(() => reason = value.trim()),
          decoration: const InputDecoration(labelText: 'Reason'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: reason.length < 3
                ? null
                : () => Navigator.pop(context, reason),
            child: const Text('Report'),
          ),
        ],
      ),
    ),
  );
}

class _ThreadReports extends StatefulWidget {
  const _ThreadReports({required this.action});
  final CommunityAction action;

  @override
  State<_ThreadReports> createState() => _ThreadReportsState();
}

class _ThreadReportsState extends State<_ThreadReports> {
  late Future<Json> _reports = widget.action('thread_reports');
  bool _busy = false;

  void _reload() {
    setState(() {
      _reports = widget.action('thread_reports');
    });
  }

  Future<void> _review(Json item, String decision) async {
    if (_busy) return;
    if (decision == 'remove') {
      final confirmed = await confirm(
        context,
        'Remove reported comment?',
        'The comment will be hidden from the thread.',
        action: 'Remove',
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await widget.action('thread_resolve', {
        'report': item['id'],
        'decision': decision,
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Comment reports'),
      titleTextStyle: communityTitleStyle(context),
      actions: [
        IconButton(
          onPressed: _busy ? null : _reload,
          tooltip: 'Refresh reports',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<Json>(
      future: _reports,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _RetryNotice(
            error: cloudError(snapshot.error!),
            retry: _reload,
          );
        }
        final reports = rows(snapshot.data?['reports']);
        if (reports.isEmpty) {
          return const Center(child: Text('No pending comment reports.'));
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            for (final report in reports)
              Card(
                child: ListTile(
                  title: Text('@${report['handle']}'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(report['body'] as String),
                      Text('Reported for: ${report['reason']}'),
                      Wrap(
                        children: [
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _review(report, 'dismiss'),
                            child: const Text('Dismiss'),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _review(report, 'remove'),
                            child: const Text('Remove comment'),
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
