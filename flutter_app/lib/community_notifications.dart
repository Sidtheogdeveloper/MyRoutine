import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud_service.dart';
import 'community_api.dart';
import 'community_comments.dart';
import 'community_sharing.dart';
import 'community_style.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';

/// A single private broadcast subscription shared by Community and its inbox.
class CommunityNotificationUpdates {
  final _changes = StreamController<void>.broadcast();
  SupabaseClient? _client;
  RealtimeChannel? _channel;
  String? _member;

  Stream<void> get stream => _changes.stream;

  void watch(SupabaseClient? client, String? member) {
    if (identical(client, _client) && _member == member) return;
    _disconnect();
    if (client == null || member == null) return;
    _client = client;
    _member = member;
    final channel = client.channel(
      'community-notifications:$member',
      opts: const RealtimeChannelConfig(private: true),
    );
    _channel = channel;
    void invalidate() {
      if (identical(_channel, channel) && !_changes.isClosed) {
        _changes.add(null);
      }
    }

    channel
        .onBroadcast(
          event: 'notification_changed',
          callback: (_) => invalidate(),
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) invalidate();
        });
  }

  void _disconnect() {
    final client = _client;
    final channel = _channel;
    _client = null;
    _channel = null;
    _member = null;
    if (client != null && channel != null) {
      unawaited(
        client
            .removeChannel(channel)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  void dispose() {
    _disconnect();
    unawaited(_changes.close());
  }
}

Future<void> showCommunityNotificationInbox(
  BuildContext context,
  CommunityAction action,
  RoutineStore store, {
  required Future<void> Function(BuildContext, String) openPost,
  String? notificationId,
  Stream<void>? changes,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _CommunityInbox(
      action: action,
      store: store,
      openPost: openPost,
      notificationId: notificationId,
      changes: changes,
    ),
  ),
);

enum _InboxSource {
  community('notification_list'),
  thread('thread_notifications');

  const _InboxSource(this.action);
  final String action;
}

class _InboxPage {
  List<Json> items = const [];
  bool hasMore = true;
  String? error;
}

class _CommunityInbox extends StatefulWidget {
  const _CommunityInbox({
    required this.action,
    required this.store,
    required this.openPost,
    this.notificationId,
    this.changes,
  });

  final CommunityAction action;
  final RoutineStore store;
  final Future<void> Function(BuildContext, String) openPost;
  final String? notificationId;
  final Stream<void>? changes;

  @override
  State<_CommunityInbox> createState() => _CommunityInboxState();
}

class _CommunityInboxState extends State<_CommunityInbox>
    with WidgetsBindingObserver {
  final _pages = {
    for (final source in _InboxSource.values) source: _InboxPage(),
  };
  StreamSubscription<void>? _subscription;
  bool _loading = false;
  bool _refreshPending = false;
  String? _opening;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = widget.changes?.listen((_) {
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(milliseconds: 150), () {
        if (mounted) unawaited(_load());
      });
    });
    unawaited(_load());
    if (widget.notificationId case final String id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_open(_InboxSource.community, id));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (_loading) {
      if (!append) _refreshPending = true;
      return;
    }
    setState(() => _loading = true);
    await Future.wait([
      for (final source in _InboxSource.values)
        if (!append || _pages[source]!.hasMore) _loadPage(source, append),
    ]);
    if (!mounted) return;
    setState(() => _loading = false);
    if (_refreshPending) {
      _refreshPending = false;
      await _load();
    }
  }

  Future<void> _loadPage(_InboxSource source, bool append) async {
    final page = _pages[source]!;
    final cursor = append && page.items.isNotEmpty ? page.items.last : null;
    try {
      final response = await widget.action(source.action, {
        if (cursor != null)
          if (source == _InboxSource.community)
            'before': cursor['id']
          else ...{
            'before_at': cursor['created_at'],
            'before_id': cursor['id'],
          },
      });
      final items = rows(response['notifications']);
      if (!mounted) return;
      page.items = [if (append) ...page.items, ...items];
      page.hasMore =
          items.length == (source == _InboxSource.community ? 50 : 30);
      page.error = null;
    } catch (error) {
      if (mounted) page.error = cloudError(error);
    }
  }

  Future<void> _open(_InboxSource source, Object id) async {
    if (_opening != null) return;
    setState(() => _opening = '${source.name}:$id');
    try {
      final response = await (source == _InboxSource.community
          ? widget.action('notification_read', {'id': id})
          : widget.action('thread_notification_read', {'notification': id}));
      if (!mounted) return;
      final notice = response['notification'] as Json;
      if (source == _InboxSource.thread) {
        await openPostThread(
          context,
          widget.action,
          {'id': notice['post'], 'caption': notice['caption']},
          focus: notice['comment'] as String,
          root: notice['root'] as String?,
        );
      } else {
        switch (notice['kind']) {
          case 'routine_share':
            await previewSharedTemplate(
              context,
              widget.action,
              widget.store,
              notice['target'] as String,
            );
          case 'follow_request':
            await openFollowRequests(context, widget.action);
          case 'new_post':
            await widget.openPost(context, notice['target'] as String);
        }
      }
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    } finally {
      if (mounted) {
        setState(() => _opening = null);
        await _load();
      }
    }
  }

  DateTime? _dateOf(Json item) =>
      DateTime.tryParse('${item['at'] ?? item['created_at'] ?? ''}');

  String _titleOf(Json item) {
    final actor = item['actor'] as Json?;
    final handle = actor?['handle'] ?? item['handle'];
    final name = handle == null ? 'Someone' : '@$handle';
    return switch (item['kind']) {
      'routine_share' => '$name shared a workout',
      'follow_request' => '$name requested to follow you',
      'new_post' => '$name shared a post',
      'reply' => '$name replied to you',
      'mention' => '$name mentioned you',
      _ => 'Community notification',
    };
  }

  IconData _iconOf(Json item) => switch (item['kind']) {
    'routine_share' => Icons.fitness_center_outlined,
    'follow_request' => Icons.person_add_outlined,
    'new_post' => Icons.article_outlined,
    'reply' => Icons.reply,
    'mention' => Icons.alternate_email,
    _ => Icons.notifications_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final items =
        [
          for (final entry in _pages.entries)
            for (final item in entry.value.items)
              (source: entry.key, item: item),
        ]..sort(
          (a, b) => (_dateOf(b.item)?.millisecondsSinceEpoch ?? 0).compareTo(
            _dateOf(a.item)?.millisecondsSinceEpoch ?? 0,
          ),
        );
    final errors = _pages.values
        .map((page) => page.error)
        .whereType<String>()
        .toSet();
    return Scaffold(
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
                  onTap: () async {
                    await openFollowRequests(context, widget.action);
                    if (mounted) await _load();
                  },
                ),
              ),
            ),
            for (final entry in items)
              Padding(
                key: ValueKey('${entry.source.name}:${entry.item['id']}'),
                padding: const EdgeInsets.only(bottom: 8),
                child: CommunitySurface(
                  emphasized: entry.item['read_at'] == null,
                  child: ListTile(
                    leading: CommunityIconTile(_iconOf(entry.item)),
                    title: Text(
                      _titleOf(entry.item),
                      style: entry.item['read_at'] == null
                          ? const TextStyle(fontWeight: FontWeight.bold)
                          : null,
                    ),
                    subtitle: switch (entry.item['preview'] ??
                        entry.item['body']) {
                      final String preview when preview.isNotEmpty => Text(
                        preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      _ => null,
                    },
                    trailing:
                        _opening == '${entry.source.name}:${entry.item['id']}'
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : entry.item['read_at'] == null
                        ? const Badge(smallSize: 8)
                        : null,
                    onTap: _opening == null
                        ? () => _open(entry.source, entry.item['id'] as Object)
                        : null,
                  ),
                ),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (errors.isNotEmpty)
              Column(
                children: [
                  for (final error in errors) Text(error),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              )
            else if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('New Community activity will appear here.'),
              ),
            if (!_loading &&
                errors.isEmpty &&
                _pages.values.any((page) => page.hasMore))
              TextButton(
                onPressed: () => _load(append: true),
                child: const Text('More notifications'),
              ),
          ],
        ),
      ),
    );
  }
}

class CommunityPostAlertButton extends StatefulWidget {
  const CommunityPostAlertButton({
    super.key,
    required this.action,
    required this.member,
    required this.handle,
  });

  final CommunityAction action;
  final String member;
  final String handle;

  @override
  State<CommunityPostAlertButton> createState() =>
      _CommunityPostAlertButtonState();
}

class _CommunityPostAlertButtonState extends State<CommunityPostAlertButton> {
  bool? _enabled;
  bool _eligible = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final response = await widget.action('post_alert_preference', {
        'member': widget.member,
      });
      if (!mounted) return;
      setState(() {
        _enabled = response['enabled'] as bool?;
        _eligible = response['eligible'] != false;
      });
    } catch (_) {
      // Unavailable and inaccessible profiles omit the control.
    }
  }

  Future<void> _toggle() async {
    final current = _enabled;
    if (current == null || !_eligible || _saving) return;
    setState(() => _saving = true);
    try {
      final response = await widget.action('set_post_alert_preference', {
        'member': widget.member,
        'enabled': !current,
      });
      if (!mounted) return;
      setState(() {
        _enabled = response['enabled'] == true;
        _eligible = response['eligible'] != false;
      });
      message(
        context,
        _enabled == true
            ? 'Post alerts enabled for @${widget.handle}.'
            : 'Post alerts disabled for @${widget.handle}.',
      );
    } catch (error) {
      if (mounted) message(context, cloudError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    if (enabled == null || !_eligible) return const SizedBox.shrink();
    return IconButton.filledTonal(
      tooltip: enabled
          ? 'Turn off post alerts for @${widget.handle}'
          : 'Turn on post alerts for @${widget.handle}',
      isSelected: enabled,
      icon: const Icon(Icons.notifications_none),
      selectedIcon: const Icon(Icons.notifications_active_outlined),
      onPressed: _saving ? null : _toggle,
    );
  }
}
