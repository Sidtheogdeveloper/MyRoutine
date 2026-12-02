import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'achievements.dart';
import 'cloud_service.dart';
import 'community_api.dart';
import 'community_challenge.dart';
import 'community_comments.dart';
import 'community_notifications.dart';
import 'community_result_card.dart';
import 'community_sharing.dart';
import 'community_style.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';

String _socialError(Object error) {
  if (error is PostgrestException) {
    if (error.code == '23505') return 'That handle is already in use.';
    if (error.code?.startsWith('PT') == true) return error.message;
  }
  if (error is FormatException) return error.message;
  if (error is StateError) return cloudError(error);
  return 'Could not complete this action. Check your connection and try again.';
}

enum _SocialSection { feed, people, profile }

enum _CreateAction { post, template, results }

Future<void> openCommunityNotifications(
  BuildContext context,
  CommunityAction action,
  RoutineStore store, {
  String? notificationId,
  String? actor,
  Stream<void>? changes,
}) => showCommunityNotificationInbox(
  context,
  action,
  store,
  notificationId: notificationId,
  changes: changes,
  openPost: (context, post) async {
    final viewer =
        actor ??
        ((await action('state'))['profile'] as Json?)?['id'] as String?;
    if (!context.mounted) return;
    if (viewer == null) {
      throw StateError('Open Community with your account first.');
    }
    await _showCommunityPost(context, action, store, viewer, post);
  },
);

Future<void> _showCommunityPost(
  BuildContext context,
  CommunityAction action,
  RoutineStore store,
  String actor,
  String post, {
  void Function(String, String, String)? onProfile,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (context) => Scaffold(
      appBar: AppBar(
        title: const Text('Post'),
        titleTextStyle: communityTitleStyle(context),
      ),
      body: _PostList(
        action: action,
        actor: actor,
        store: store,
        post: post,
        onProfile: onProfile,
        onBlock: () => Navigator.of(context).pop(),
      ),
    ),
  ),
);

class CommunitySocial extends StatefulWidget {
  const CommunitySocial({
    super.key,
    required this.action,
    required this.state,
    required this.store,
    required this.reload,
    this.profileOnly = false,
    this.showProfile,
    this.onSectionChanged,
    this.notificationChanges,
  });

  final CommunityAction action;
  final Json state;
  final RoutineStore store;
  final Future<void> Function() reload;
  final bool profileOnly;
  final VoidCallback? showProfile;
  final VoidCallback? onSectionChanged;
  final Stream<void>? notificationChanges;

  @override
  State<CommunitySocial> createState() => _CommunitySocialState();
}

class _CommunitySocialState extends State<CommunitySocial> {
  late _SocialSection _section = widget.profileOnly
      ? _SocialSection.profile
      : _SocialSection.feed;
  int _feedVersion = 0;

  Json get _profile =>
      Map<String, dynamic>.from(widget.state['profile'] as Map);
  String get _actor => _profile['id'] as String;
  int get _followRequestCount => integer(widget.state['follow_request_count']);
  int get _notificationCount =>
      integer(widget.state['notification_unread_count'], _followRequestCount);

  void _refreshFeed() => setState(() => _feedVersion++);

  void _showSection(_SocialSection section) {
    if (section == _section) return;
    setState(() => _section = section);
    widget.onSectionChanged?.call();
  }

  Future<void> _openPost(String post) async {
    await _showCommunityPost(
      context,
      widget.action,
      widget.store,
      _actor,
      post,
      onProfile: _openProfile,
    );
    if (mounted) _refreshFeed();
  }

  Future<void> _openLikedPosts() async {
    widget.onSectionChanged?.call();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: const Text('Liked posts'),
            titleTextStyle: communityTitleStyle(context),
          ),
          body: _PostList(
            action: widget.action,
            actor: _actor,
            store: widget.store,
            likedOnly: true,
            onProfile: _openProfile,
          ),
        ),
      ),
    );
    if (mounted) _refreshFeed();
  }

  Future<void> _editProfile() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          CommunityProfileEditor(action: widget.action, profile: _profile),
    );
    if (saved != true || !mounted) return;
    await widget.reload();
    if (mounted) _refreshFeed();
  }

  Future<void> _compose() async {
    final milestones = [
      for (final trophy in trophies(widget.store.stats))
        if (trophy.progress >= trophy.target ||
            (widget.store.data['unlocks'] as Map?)?.containsKey(trophy.id) ==
                true)
          trophy.name,
    ];
    final posted = await showDialog<bool>(
      context: context,
      builder: (_) => _PostComposer(
        action: widget.action,
        milestones: milestones,
        privateProfile: _profile['private'] == true,
      ),
    );
    if (posted == true && mounted) _refreshFeed();
  }

  Future<void> _publishTemplate() async {
    final published = await shareWorkoutTemplate(
      context,
      action: widget.action,
      store: widget.store,
      publish: true,
      privateProfile: _profile['private'] == true,
    );
    if (published && mounted) _refreshFeed();
  }

  Future<void> _shareResult() async {
    final published = await shareWorkoutResult(
      context,
      action: widget.action,
      store: widget.store,
      privateProfile: _profile['private'] == true,
    );
    if (published && mounted) _refreshFeed();
  }

  Future<void> _openCreateMenu() async {
    final choice = await showModalBottomSheet<_CreateAction>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined),
              title: const Text('Create post'),
              onTap: () => Navigator.pop(sheet, _CreateAction.post),
            ),
            ListTile(
              leading: const Icon(Icons.fitness_center_outlined),
              title: const Text('Post template'),
              onTap: () => Navigator.pop(sheet, _CreateAction.template),
            ),
            ListTile(
              enabled: widget.store.workouts.isNotEmpty,
              leading: const Icon(Icons.insights_outlined),
              title: const Text('Share workout results'),
              subtitle: widget.store.workouts.isEmpty
                  ? const Text('Save a workout to share its results.')
                  : null,
              onTap: () => Navigator.pop(sheet, _CreateAction.results),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case _CreateAction.post:
        await _compose();
      case _CreateAction.template:
        await _publishTemplate();
      case _CreateAction.results:
        await _shareResult();
    }
  }

  Future<void> _openNotifications() async {
    await openCommunityNotifications(
      context,
      widget.action,
      widget.store,
      actor: _actor,
      changes: widget.notificationChanges,
    );
    if (mounted) await widget.reload();
  }

  Future<void> _openFollowRequests() async {
    await openFollowRequests(context, widget.action);
    if (mounted) await widget.reload();
  }

  Future<void> _openProfile(String id, String name, String handle) async {
    if (id == _actor) {
      widget.showProfile?.call();
      return;
    }
    var relationshipChanged = false;
    final blocked = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(name),
            titleTextStyle: communityTitleStyle(context),
          ),
          body: _PostList(
            action: widget.action,
            actor: _actor,
            author: id,
            store: widget.store,
            header: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: CommunitySurface(
                emphasized: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      leading: _Avatar(name: name),
                      title: Text('@$handle'),
                      textColor: context.colors.onPrimaryContainer,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            tooltip: 'Send workout to @$handle',
                            icon: const Icon(Icons.send_outlined),
                            onPressed: () => shareWorkoutTemplate(
                              context,
                              action: widget.action,
                              store: widget.store,
                              recipient: {'id': id, 'handle': handle},
                            ),
                          ),
                        ],
                      ),
                    ),
                    _ProfileFollowControls(
                      action: widget.action,
                      member: id,
                      handle: handle,
                      onChanged: () => relationshipChanged = true,
                    ),
                    _ProfileBio(action: widget.action, member: id),
                  ],
                ),
              ),
            ),
            onBlock: () => Navigator.of(context).pop(true),
          ),
        ),
      ),
    );
    if ((blocked == true || relationshipChanged) && mounted) _refreshFeed();
  }

  Widget _profileHeader(BuildContext context) {
    final profile = _profile;
    final name = profile['name'] as String;
    final bio = (profile['bio'] as String? ?? '').trim();
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CommunitySurface(
            emphasized: true,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _Avatar(name: name, size: 56, prominent: true),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: communityTitleStyle(context)
                                  ?.copyWith(color: colors.onPrimaryContainer),
                            ),
                            Row(
                              children: [
                                if (profile['private'] == true)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 5),
                                    child: Icon(
                                      Icons.lock_outline,
                                      size: 15,
                                      color: colors.onPrimaryContainer,
                                      semanticLabel: 'Private profile',
                                    ),
                                  ),
                                Flexible(
                                  child: Text(
                                    '@${profile['handle']}',
                                    style: TextStyle(
                                      color: colors.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Edit profile',
                        onPressed: _editProfile,
                        color: colors.onPrimaryContainer,
                        icon: const Icon(Icons.edit_outlined),
                      ),
                    ],
                  ),
                  if (bio.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      bio,
                      style: TextStyle(color: colors.onPrimaryContainer),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final followers in [true, false])
                        OutlinedButton(
                          onPressed: () => _openConnections(followers),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colors.onPrimaryContainer,
                          ),
                          child: Text(followers ? 'Followers' : 'Following'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (profile['private'] == true || _followRequestCount > 0)
            CommunitySurface(
              child: ListTile(
                leading: const CommunityIconTile(Icons.person_add_outlined),
                title: const Text('Follow requests'),
                subtitle: _followRequestCount > 0
                    ? Text('$_followRequestCount pending')
                    : null,
                trailing: const Icon(Icons.chevron_right),
                onTap: _openFollowRequests,
              ),
            ),
          CommunitySurface(
            child: ListTile(
              leading: const CommunityIconTile(Icons.favorite_border),
              title: const Text('Liked posts'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openLikedPosts,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.profileOnly)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 10, 4),
            child: Row(
              children: [
                if (_section == _SocialSection.feed)
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => _showSection(_SocialSection.people),
                      icon: const Icon(Icons.search),
                      label: const Text(
                        'Search Community',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: FilledButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _showSection(_SocialSection.feed),
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Back to feed'),
                      ),
                    ),
                  ),
                IconButton.filled(
                  tooltip: 'Create in Community',
                  onPressed: _openCreateMenu,
                  icon: const Icon(Icons.add),
                ),
                IconButton(
                  tooltip: 'Shared with me',
                  onPressed: () =>
                      showTemplateInbox(context, widget.action, widget.store),
                  icon: const Icon(Icons.inbox_outlined),
                ),
                IconButton(
                  tooltip: _notificationCount == 0
                      ? 'Community notifications'
                      : 'Community notifications, $_notificationCount unread',
                  onPressed: _openNotifications,
                  icon: ExcludeSemantics(
                    child: Badge.count(
                      count: _notificationCount,
                      isLabelVisible: _notificationCount > 0,
                      child: const Icon(Icons.notifications_outlined),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: switch (_section) {
            _SocialSection.feed => _PostList(
              key: ValueKey((_actor, _feedVersion, 'feed')),
              action: widget.action,
              actor: _actor,
              store: widget.store,
              onProfile: _openProfile,
              onBlock: _refreshFeed,
            ),
            _SocialSection.people => _People(
              key: ValueKey(_actor),
              action: widget.action,
              onProfile: _openProfile,
              onPost: _openPost,
              onChallenge: (challenge) async {
                await openCommunityChallenge(
                  context,
                  widget.action,
                  challenge,
                  _actor,
                );
                if (mounted) await widget.reload();
              },
              store: widget.store,
            ),
            _SocialSection.profile => _PostList(
              key: ValueKey((_actor, _feedVersion, 'profile')),
              action: widget.action,
              actor: _actor,
              store: widget.store,
              author: _actor,
              header: _profileHeader(context),
            ),
          },
        ),
      ],
    );
  }

  Future<void> _openConnections(bool followers) async {
    final selected = await Navigator.of(context).push<Json>(
      MaterialPageRoute(
        builder: (_) =>
            _ConnectionsPage(action: widget.action, followers: followers),
      ),
    );
    if (selected != null && mounted) {
      await _openProfile(
        selected['id'] as String,
        selected['name'] as String,
        selected['handle'] as String,
      );
    }
  }
}

class CommunityProfileEditor extends StatefulWidget {
  const CommunityProfileEditor({
    super.key,
    required this.action,
    this.profile,
    this.initialName = '',
  });

  final CommunityAction action;
  final Json? profile;
  final String initialName;

  @override
  State<CommunityProfileEditor> createState() => _CommunityProfileEditorState();
}

class _CommunityProfileEditorState extends State<CommunityProfileEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.profile?['name'] as String? ?? widget.initialName,
  );
  late final _handle = TextEditingController(
    text: widget.profile?['handle'] as String? ?? '',
  );
  late final _bio = TextEditingController(
    text: widget.profile?['bio'] as String? ?? '',
  );
  late bool _private = widget.profile?['private'] != false;
  String? _error;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.action('result_save_profile', {
        'name': _name.text.trim(),
        'handle': _handle.text.trim().toLowerCase(),
        'private': _private,
        'bio': _bio.text.trim(),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = _socialError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _handle.dispose();
    _bio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(
        widget.profile == null ? 'Create community profile' : 'Edit profile',
      ),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              enabled: !_saving,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? 'Enter a name.' : null,
            ),
            TextFormField(
              controller: _handle,
              enabled: !_saving,
              maxLength: 24,
              decoration: const InputDecoration(
                labelText: 'Handle',
                prefixText: '@',
              ),
              validator: (value) =>
                  RegExp(r'^[a-z0-9_]{3,24}$')
                      .hasMatch((value ?? '').trim().toLowerCase())
                  ? null
                  : 'Use 3–24 letters, digits, or underscores.',
            ),
            TextFormField(
              controller: _bio,
              enabled: !_saving,
              maxLength: 150,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Bio'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Private profile'),
              subtitle: const Text(
                'Approve followers before they can see your posts.',
              ),
              value: _private,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _private = value),
            ),
            if (_error != null) _SocialProblem(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save profile'),
        ),
      ],
    ),
  );
}

class _ProfileBio extends StatefulWidget {
  const _ProfileBio({required this.action, required this.member});

  final CommunityAction action;
  final String member;

  @override
  State<_ProfileBio> createState() => _ProfileBioState();
}

class _ProfileBioState extends State<_ProfileBio> {
  late final _profile = widget.action('result_profile', {
    'member': widget.member,
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(
    future: _profile,
    builder: (context, snapshot) {
      final bio = snapshot.data?['bio'] as String? ?? '';
      return bio.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  bio,
                  style: TextStyle(color: context.colors.onPrimaryContainer),
                ),
              ),
            );
    },
  );
}

class _ProfileFollowControls extends StatefulWidget {
  const _ProfileFollowControls({
    required this.action,
    required this.member,
    required this.handle,
    required this.onChanged,
  });

  final CommunityAction action;
  final String member, handle;
  final VoidCallback onChanged;

  @override
  State<_ProfileFollowControls> createState() => _ProfileFollowControlsState();
}

class _ProfileFollowControlsState extends State<_ProfileFollowControls> {
  late Future<Json> _relationship = _load();
  Json? _updatedStatus;

  Future<Json> _load() => widget.action('follow_status', {
    'member': widget.member,
    'handle': widget.handle,
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(
    future: _relationship,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _relationship = _load()),
              child: const Text('Retry follow status'),
            ),
          ),
        );
      }
      if ((_updatedStatus ?? snapshot.data?['relationship'])
          case final Json status) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _FollowButton(
                action: widget.action,
                member: widget.member,
                handle: widget.handle,
                status: status,
                onChanged: (value) {
                  setState(() => _updatedStatus = value);
                  widget.onChanged();
                },
              ),
              if (status['following'] == true)
                CommunityPostAlertButton(
                  action: widget.action,
                  member: widget.member,
                  handle: widget.handle,
                ),
            ],
          ),
        );
      }
      return const SizedBox.shrink();
    },
  );
}

class _FollowButton extends StatefulWidget {
  const _FollowButton({
    required this.action,
    required this.member,
    required this.handle,
    required this.status,
    required this.onChanged,
    this.compact = false,
  });

  final CommunityAction action;
  final String member, handle;
  final Json status;
  final ValueChanged<Json> onChanged;
  final bool compact;

  @override
  State<_FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<_FollowButton> {
  bool _working = false;

  Future<void> _toggle() async {
    if (_working) return;
    final following = widget.status['following'] as bool?;
    setState(() => _working = true);
    try {
      if (following != null &&
          !await confirm(
            context,
            following
                ? 'Unfollow @${widget.handle}?'
                : 'Cancel follow request?',
            following
                ? 'Their post alerts will also turn off.'
                : 'You can request to follow this account again.',
            action: following ? 'Unfollow' : 'Cancel request',
          )) {
        return;
      }
      if (!mounted) return;
      final result = await widget.action(
        following == null ? 'follow' : 'unfollow',
        {'member': widget.member, 'handle': widget.handle},
      );
      if (!mounted) return;
      if (result['relationship'] case final Json status) {
        widget.onChanged(status);
      }
    } catch (error) {
      if (mounted) message(context, _socialError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = switch (widget.status['following']) {
      true => 'Following',
      false => 'Requested',
      _ => widget.status['follows_you'] == true ? 'Follow back' : 'Follow',
    };
    if (!widget.compact) {
      return FilledButton.tonal(
        onPressed: _working ? null : _toggle,
        child: Text(label),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 112),
      child: TextButton(
        onPressed: _working ? null : _toggle,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
        child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

class _ConnectionsPage extends StatefulWidget {
  const _ConnectionsPage({required this.action, required this.followers});

  final CommunityAction action;
  final bool followers;

  @override
  State<_ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<_ConnectionsPage> {
  final _people = <Json>[];
  String? _error;
  bool _loading = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final result = await widget.action(
        widget.followers ? 'result_followers' : 'result_following',
        {if (_people.isNotEmpty) 'after': _people.last['handle']},
      );
      final people = rows(result['profiles']);
      if (mounted) {
        setState(() {
          _people.addAll(people);
          _hasMore = people.length == 25;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _socialError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.followers ? 'Followers' : 'Following')),
    body: ListView.builder(
      itemCount: _people.length + 1,
      itemBuilder: (context, index) {
        if (index == _people.length) {
          if (_loading) return const LinearProgressIndicator();
          if (_error case final String error) {
            return ListTile(
              title: Text(error),
              trailing: TextButton(
                onPressed: _load,
                child: const Text('Retry'),
              ),
            );
          }
          if (_people.isEmpty) {
            return ListTile(
              title: Text(
                widget.followers
                    ? 'No followers yet.'
                    : 'You aren’t following anyone yet.',
              ),
            );
          }
          return _hasMore
              ? TextButton(onPressed: _load, child: const Text('Load more'))
              : const SizedBox.shrink();
        }
        final person = _people[index];
        return ListTile(
          leading: _Avatar(name: person['name'] as String),
          title: Text(person['name'] as String),
          subtitle: Text('@${person['handle']}'),
          onTap: () => Navigator.pop(context, person),
        );
      },
    ),
  );
}

class _SocialProblem extends StatelessWidget {
  const _SocialProblem(this.text, {this.retry});

  final String text;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      if (retry != null)
        TextButton(onPressed: retry, child: const Text('Retry')),
    ],
  );
}

class _PostList extends StatefulWidget {
  const _PostList({
    super.key,
    required this.action,
    required this.actor,
    required this.store,
    this.author,
    this.post,
    this.likedOnly = false,
    this.header,
    this.onProfile,
    this.onBlock,
  });

  final CommunityAction action;
  final String actor;
  final RoutineStore store;
  final String? author;
  final String? post;
  final bool likedOnly;
  final Widget? header;
  final void Function(String id, String name, String handle)? onProfile;
  final VoidCallback? onBlock;

  @override
  State<_PostList> createState() => _PostListState();
}

class _PostListState extends State<_PostList> {
  final List<Json> _posts = [];
  final Set<Object?> _reacting = {};
  String? _error;
  bool _loading = false;
  bool _hasMore = true;
  int _generation = 0;
  Json? _cursor;

  @override
  void initState() {
    super.initState();
    _fetch(reset: true);
  }

  Future<void> _like(Json post) async {
    final id = post['id'];
    if (_reacting.contains(id)) return;
    setState(() => _reacting.add(id));
    try {
      final result = await widget.action('react_post', {
        'post': id,
        'liked': post['liked'] != true,
      });
      if (!mounted) return;
      final index = _posts.indexWhere((item) => item['id'] == id);
      if (index >= 0) {
        setState(() {
          if (widget.likedOnly && result['liked'] == false) {
            _posts.removeAt(index);
          } else {
            _posts[index] = {..._posts[index], ...result};
          }
        });
      }
    } catch (error) {
      if (mounted) message(context, _socialError(error));
    } finally {
      if (mounted) setState(() => _reacting.remove(id));
    }
  }

  Future<void> _fetch({bool reset = false}) async {
    if (_loading && !reset) return;
    final generation = ++_generation;
    final cursor = reset ? null : _cursor;
    setState(() {
      if (reset) {
        _posts.clear();
        _hasMore = true;
        _cursor = null;
      }
      _error = null;
      _loading = true;
    });
    try {
      final post = widget.post;
      final result = post != null
          ? await widget.action('open_post', {'post': post})
          : await widget.action(widget.likedOnly ? 'liked_posts' : 'feed', {
              if (!widget.likedOnly && widget.author != null)
                'member': widget.author,
              if (cursor != null) 'before_at': cursor['created_at'],
              if (cursor != null) 'before_id': cursor['id'],
            });
      if (!mounted || generation != _generation) return;
      final posts = rows(result['posts']);
      if (posts.isNotEmpty) {
        try {
          final cards = await widget.action('result_cards', {
            'posts': posts.map((post) => post['id']).toList(),
          });
          for (final post in posts) {
            post['workout_card'] = (cards['cards'] as Map?)?[post['id']];
          }
        } on StateError catch (error) {
          if (error.message !=
              'Community is not available on this server yet.') {
            rethrow;
          }
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _posts.addAll(posts);
        if (posts.isNotEmpty) _cursor = posts.last;
        _hasMore = post == null && posts.length == 25;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = _socialError(error));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _postAction(String operation, Json post) async {
    final id = post['id'];
    final author = post['author'];
    String? reason;
    if (operation == 'report_post') {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => const _ReportDialog(),
      );
      if (reason == null || !mounted) return;
    }
    if (operation == 'block') {
      final confirmed = await confirm(
        context,
        'Block @${post['handle']}?',
        'You will no longer see each other’s profiles or posts.',
        action: 'Block',
      );
      if (!confirmed || !mounted) return;
    }
    if (operation == 'delete_post') {
      final confirmed = await confirm(
        context,
        'Delete post?',
        'The photo and caption will be removed.',
        action: 'Delete',
      );
      if (!confirmed || !mounted) return;
    }

    try {
      await widget.action(operation, {
        'post': id,
        'member': author,
        'reason': ?reason,
      });
      if (!mounted) return;
      if (operation == 'report_post') {
        message(context, 'Report sent for review.');
      } else if (operation == 'block') {
        await _fetch(reset: true);
        if (mounted) widget.onBlock?.call();
      } else {
        await _fetch(reset: true);
      }
    } catch (error) {
      if (mounted) message(context, _socialError(error));
    }
  }

  void _relationshipChanged(String author, Json status) {
    if (status['private'] == true && status['following'] != true) {
      unawaited(_fetch(reset: true));
      return;
    }
    setState(() {
      for (final post in _posts.where((post) => post['author'] == author)) {
        post['relationship'] = status;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => _fetch(reset: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 20),
        itemCount: _posts.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            final header = widget.header;
            if (header == null) return const SizedBox.shrink();
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 648),
                child: header,
              ),
            );
          }
          if (index == _posts.length + 1) {
            if (_loading) {
              return const Padding(
                padding: EdgeInsets.all(18),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (_error != null) {
              return _SocialProblem(
                _error!,
                retry: () => _fetch(reset: _posts.isEmpty),
              );
            }
            if (_hasMore) {
              return Center(
                child: OutlinedButton(
                  onPressed: _fetch,
                  child: const Text('Load more'),
                ),
              );
            }
            if (_posts.isEmpty) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                child: CommunitySurface(
                  child: ListTile(
                    leading: CommunityIconTile(
                      widget.likedOnly
                          ? Icons.favorite_border
                          : Icons.article_outlined,
                    ),
                    title: Text(
                      widget.likedOnly
                          ? 'Posts you like appear here.'
                          : widget.post != null
                          ? 'This post is unavailable.'
                          : 'No posts to show yet.',
                    ),
                  ),
                ),
              );
            }
            return const SizedBox.shrink();
          }

          final post = _posts[index - 1];
          final own = post['author'] == widget.actor;
          final name = post['name'] as String;
          final handle = post['handle'] as String;
          final posted = DateTime.tryParse(post['created_at'] as String);
          final template = post['template'] as Json?;
          final theme = Theme.of(context);
          final liked = post['liked'] == true;
          return Padding(
            key: ValueKey(post['id']),
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: CommunitySurface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              leading: _Avatar(name: name),
                              title: Text(
                                name,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -.2,
                                ),
                              ),
                              subtitle: Text(
                                '@$handle${posted == null ? '' : ' · ${dateKey(posted.toLocal())}'}',
                              ),
                              onTap: widget.onProfile == null
                                  ? null
                                  : () => widget.onProfile!(
                                      post['author'] as String,
                                      name,
                                      handle,
                                    ),
                            ),
                          ),
                          if (!own &&
                              widget.author != post['author'] &&
                              post['relationship'] is Json)
                            _FollowButton(
                              action: widget.action,
                              member: post['author'] as String,
                              handle: handle,
                              status: post['relationship'] as Json,
                              compact: true,
                              onChanged: (status) => _relationshipChanged(
                                post['author'] as String,
                                status,
                              ),
                            ),
                          PopupMenuButton<String>(
                            tooltip: 'Post options',
                            onSelected: (operation) =>
                                _postAction(operation, post),
                            itemBuilder: (_) => own
                                ? const [
                                    PopupMenuItem(
                                      value: 'delete_post',
                                      child: Text('Delete post'),
                                    ),
                                  ]
                                : const [
                                    PopupMenuItem(
                                      value: 'report_post',
                                      child: Text('Report post'),
                                    ),
                                    PopupMenuItem(
                                      value: 'block',
                                      child: Text('Block account'),
                                    ),
                                  ],
                          ),
                        ],
                      ),
                      if (post['has_photo'] == true)
                        _PostPhoto(
                          action: widget.action,
                          id: post['id'] as String,
                        ),
                      if (post['workout_card'] case final Json card)
                        WorkoutResultCard(card: card),
                      if (template != null)
                        Card(
                          margin: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: ListTile(
                            leading: const CommunityIconTile(
                              Icons.fitness_center_outlined,
                            ),
                            title: Text('${template['title']}'),
                            subtitle: Text(
                              '${template['exercises']} exercises',
                            ),
                            trailing: const Icon(Icons.bookmark_add_outlined),
                            onTap: () => previewSharedTemplate(
                              context,
                              widget.action,
                              widget.store,
                              template['id'] as String,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: liked ? 'Unlike post' : 'Like post',
                              color: liked ? theme.colorScheme.primary : null,
                              onPressed: _reacting.contains(post['id'])
                                  ? null
                                  : () => _like(post),
                              icon: Icon(
                                liked ? Icons.favorite : Icons.favorite_border,
                              ),
                            ),
                            if (integer(post['likes']) > 0)
                              Text(
                                '${post['likes']}',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            IconButton(
                              tooltip: 'Comments',
                              onPressed: () =>
                                  openPostThread(context, widget.action, post),
                              icon: const Icon(Icons.chat_bubble_outline),
                            ),
                          ],
                        ),
                      ),
                      if (post['milestone'] case final String milestone)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                          child: Row(
                            children: [
                              Icon(
                                Icons.emoji_events_outlined,
                                size: 18,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  milestone,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (template?['title'] != post['caption'])
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '$handle  ',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                TextSpan(text: post['caption'] as String),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, this.size = 40, this.prominent = false});
  final String name;
  final double size;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: prominent ? colors.primary : colors.primaryContainer,
            borderRadius: BorderRadius.circular(size * .29),
          ),
          child: Center(
            child: Text(
              name.trim().isEmpty
                  ? '?'
                  : name.trim().characters.first.toUpperCase(),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontSize: size * .44,
                fontWeight: FontWeight.w900,
                color: prominent ? colors.onPrimary : colors.onPrimaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PostPhoto extends StatefulWidget {
  const _PostPhoto({required this.action, required this.id});

  final CommunityAction action;
  final String id;

  @override
  State<_PostPhoto> createState() => _PostPhotoState();
}

class _PostPhotoState extends State<_PostPhoto> {
  late Future<Uint8List?> _bytes = _load();

  Future<Uint8List?> _load() async {
    final result = await widget.action('post_photo', {'post': widget.id});
    final image = result['photo'];
    return image is String
        ? base64.decode(image.replaceAll(RegExp(r'\s'), ''))
        : null;
  }

  @override
  void didUpdateWidget(covariant _PostPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _bytes = _load();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 1,
    child: ColoredBox(
      color: context.colors.surfaceContainerHighest,
      child: FutureBuilder<Uint8List?>(
        future: _bytes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: _SocialProblem(
                _socialError(snapshot.error!),
                retry: () => setState(() {
                  _bytes = _load();
                }),
              ),
            );
          }
          final bytes = snapshot.data;
          if (bytes == null) {
            return const Center(child: Text('Photo unavailable.'));
          }
          return Image.memory(
            bytes,
            fit: BoxFit.contain,
            semanticLabel: 'Workout post photo',
            errorBuilder: (_, _, _) =>
                const Center(child: Text('Photo unavailable.')),
          );
        },
      ),
    ),
  );
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({this.profile = false});

  final bool profile;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.profile ? 'Report profile' : 'Report post'),
    content: TextField(
      controller: _reason,
      maxLength: 600,
      maxLines: 3,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Reason for reporting'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _reason.text.trim().isEmpty
            ? null
            : () => Navigator.of(context).pop(_reason.text.trim()),
        child: const Text('Send report'),
      ),
    ],
  );
}

class _PostComposer extends StatefulWidget {
  const _PostComposer({
    required this.action,
    required this.milestones,
    required this.privateProfile,
  });

  final CommunityAction action;
  final List<String> milestones;
  final bool privateProfile;

  @override
  State<_PostComposer> createState() => _PostComposerState();
}

class _PostComposerState extends State<_PostComposer> {
  final _caption = TextEditingController();
  String? _milestone;
  Uint8List? _photo;
  bool _public = false;
  bool _pickingPhoto = false;
  bool _posting = false;
  String? _error;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<Uint8List> _preparePhoto(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        const maxDimension = 680;
        final scale = math.min(
          1.0,
          maxDimension / math.max(descriptor.width, descriptor.height),
        );
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).round()),
          targetHeight: math.max(1, (descriptor.height * scale).round()),
        );
        try {
          final frame = await codec.getNextFrame();
          try {
            final encoded = await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            if (encoded == null || encoded.lengthInBytes > 2000000) {
              throw const FormatException('Choose a photo under 2 MB.');
            }
            return Uint8List.sublistView(encoded);
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> _pickPhoto() async {
    setState(() {
      _pickingPhoto = true;
      _error = null;
    });
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png'],
      );
      if (file == null || !mounted) return;
      if ((await file.length() ?? 0) > 20000000) {
        throw const FormatException('Choose a JPEG or PNG photo under 20 MB.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length > 20000000) {
        throw const FormatException('Choose a JPEG or PNG photo under 20 MB.');
      }
      final prepared = await _preparePhoto(bytes);
      if (mounted) setState(() => _photo = prepared);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not open this photo. Try another one.');
      }
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  Future<void> _post() async {
    final caption = _caption.text.trim();
    final photo = _photo;
    if (_posting || _pickingPhoto || caption.isEmpty) return;
    setState(() {
      _posting = true;
      _error = null;
    });
    try {
      await widget.action('create_post', {
        'caption': caption,
        'audience': _public && !widget.privateProfile ? 'public' : 'followers',
        if (_milestone != null) 'milestone': _milestone,
        if (photo != null) 'photo': base64Encode(photo),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = _socialError(error));
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_posting,
    child: AlertDialog(
      title: const Text('Create post'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _caption,
              enabled: !_posting,
              minLines: 3,
              maxLines: 6,
              maxLength: 1500,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Caption',
                hintText: 'Share a moment from your training',
                alignLabelWithHint: true,
              ),
            ),
            if (widget.milestones.isNotEmpty)
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _milestone ?? '',
                decoration: const InputDecoration(labelText: 'Milestone'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('None')),
                  for (final name in widget.milestones.toSet())
                    DropdownMenuItem(
                      value: name,
                      child: Text(name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _posting
                    ? null
                    : (name) => setState(() {
                        _milestone = name == '' ? null : name;
                      }),
              ),
            const SizedBox(height: 12),
            if (_photo case final photo?) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(photo, fit: BoxFit.contain, height: 160),
              ),
              TextButton.icon(
                onPressed: _posting
                    ? null
                    : () => setState(() => _photo = null),
                icon: const Icon(Icons.close),
                label: const Text('Remove photo'),
              ),
            ] else
              OutlinedButton.icon(
                onPressed: _pickingPhoto || _posting ? null : _pickPhoto,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(_pickingPhoto ? 'Preparing photo…' : 'Add photo'),
              ),
            const SizedBox(height: 12),
            if (widget.privateProfile)
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.lock_outline),
                title: Text('Followers only'),
                subtitle: Text('Your profile is private.'),
              )
            else
              DropdownButtonFormField<bool>(
                initialValue: _public,
                decoration: const InputDecoration(labelText: 'Who can see it?'),
                items: const [
                  DropdownMenuItem(value: false, child: Text('Followers only')),
                  DropdownMenuItem(
                    value: true,
                    child: Text('Everyone in Community'),
                  ),
                ],
                onChanged: _posting
                    ? null
                    : (value) => setState(() => _public = value ?? false),
              ),
            if (_error != null) _SocialProblem(_error!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _posting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _posting || _pickingPhoto || _caption.text.trim().isEmpty
              ? null
              : _post,
          child: Text(_posting ? 'Posting…' : 'Post'),
        ),
      ],
    ),
  );
}

enum _DiscoveryKind { people, gyms, templates, posts, challenges }

class _People extends StatefulWidget {
  const _People({
    super.key,
    required this.action,
    required this.onProfile,
    required this.onPost,
    required this.onChallenge,
    required this.store,
  });

  final CommunityAction action;
  final RoutineStore store;
  final void Function(String id, String name, String handle) onProfile;
  final void Function(String id) onPost;
  final void Function(Json challenge) onChallenge;

  @override
  State<_People> createState() => _PeopleState();
}

class _PeopleState extends State<_People> {
  final _search = TextEditingController();
  final _working = <String>{};
  late Future<Json> _people;
  String _query = '';
  Timer? _searchDelay;

  @override
  void initState() {
    super.initState();
    _people = _load();
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<Json> _load() => _query.isEmpty
      ? widget.action('people', {'search': ''})
      : widget.action('search_community', {'query': _query});

  Future<void> _refresh() async {
    final people = _load();
    setState(() {
      _people = people;
    });
    try {
      await people;
    } catch (_) {
      // The FutureBuilder presents the error and retry control.
    }
  }

  void _submitSearch() {
    _searchDelay?.cancel();
    final query = _search.text.trim().toLowerCase().replaceFirst(
      RegExp(r'^@'),
      '',
    );
    if (query == _query) return;
    _query = query;
    unawaited(_refresh());
  }

  Future<void> _update(String action, Json person) async {
    if (action == 'send_template') {
      await shareWorkoutTemplate(
        context,
        action: widget.action,
        store: widget.store,
        recipient: person,
      );
      return;
    }
    final id = person['id'] as String;
    if (_working.contains(id)) return;
    String? reason;
    if (action == 'report_profile') {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => const _ReportDialog(profile: true),
      );
      if (reason == null || !mounted || _working.contains(id)) return;
    }
    if (action == 'block') {
      final approved = await confirm(
        context,
        'Block @${person['handle']}?',
        'You will stop seeing each other in Community.',
        action: 'Block',
      );
      if (!approved || !mounted || _working.contains(id)) return;
    }
    setState(() => _working.add(id));
    try {
      await widget.action(action, {'member': id, 'reason': ?reason});
      if (mounted) {
        if (reason != null) {
          message(context, 'Profile reported');
        } else {
          await _refresh();
        }
      }
    } catch (error) {
      if (mounted) message(context, _socialError(error));
    } finally {
      if (mounted) setState(() => _working.remove(id));
    }
  }

  Widget _person(Json person) {
    final working = _working.contains(person['id']);
    final following = person['following'];
    final private = person['private'] == true;
    return CommunitySurface(
      child: ListTile(
        leading: _Avatar(name: person['name'] as String),
        title: Text(person['name'] as String),
        subtitle: Text('@${person['handle']}${private ? ' · Private' : ''}'),
        onTap: () => widget.onProfile(
          person['id'] as String,
          person['name'] as String,
          person['handle'] as String,
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'Actions for @${person['handle']}',
          enabled: !working,
          onSelected: (action) => _update(action, person),
          itemBuilder: (_) => [
            if (following == null)
              PopupMenuItem(
                value: 'follow',
                child: Text(private ? 'Request to follow' : 'Follow'),
              )
            else
              PopupMenuItem(
                value: 'unfollow',
                child: Text(following == true ? 'Unfollow' : 'Cancel request'),
              ),
            const PopupMenuItem(value: 'block', child: Text('Block')),
            if (!private || following == true)
              const PopupMenuItem(
                value: 'send_template',
                child: Text('Send workout template'),
              ),
            const PopupMenuItem(
              value: 'report_profile',
              child: Text('Report profile'),
            ),
          ],
          child: Chip(
            label: Text(switch (following) {
              true => 'Following',
              false => 'Requested',
              _ => 'Follow',
            }),
          ),
        ),
      ),
    );
  }

  Widget _discoveryTile(_DiscoveryKind kind, Json item) => switch (kind) {
    _DiscoveryKind.people => _person(item),
    _DiscoveryKind.gyms => CommunitySurface(
      child: ListTile(
        leading: const CommunityIconTile(Icons.storefront_outlined),
        title: Text('${item['name']}'),
        subtitle: Text('Verified gym · ${item['location']}'),
        trailing: const Icon(Icons.verified_outlined),
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('${item['name']}'),
            content: Text(
              '${item['location']}\n\nAsk your gym for an invitation code, then open My Gym to join.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    ),
    _DiscoveryKind.templates => CommunitySurface(
      child: ListTile(
        leading: const CommunityIconTile(Icons.fitness_center_outlined),
        title: Text('${item['title']}'),
        subtitle: Text(
          'Workout template · ${item['sender_name']} · ${item['exercises']} exercises',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => previewSharedTemplate(
          context,
          widget.action,
          widget.store,
          item['id'] as String,
        ),
      ),
    ),
    _DiscoveryKind.posts => CommunitySurface(
      child: ListTile(
        leading: const CommunityIconTile(Icons.article_outlined),
        title: Text(
          '${item['caption']}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('Post · @${item['handle']}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => widget.onPost(item['id'] as String),
      ),
    ),
    _DiscoveryKind.challenges => CommunitySurface(
      child: ListTile(
        leading: const CommunityIconTile(Icons.timer_outlined),
        title: Text('${item['title']}'),
        subtitle: const Text('Challenge'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => widget.onChallenge(item),
      ),
    ),
  };

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _refresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        TextField(
          controller: _search,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _submitSearch(),
          onChanged: (_) {
            _searchDelay?.cancel();
            _searchDelay = Timer(
              const Duration(milliseconds: 350),
              _submitSearch,
            );
          },
          decoration: InputDecoration(
            labelText: 'Search Community',
            helperText: 'Use * for a wildcard or | for alternatives',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(
              tooltip: 'Search',
              icon: const Icon(Icons.search),
              onPressed: _submitSearch,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FutureBuilder<Json>(
          future: _people,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return _SocialProblem(
                _socialError(snapshot.error!),
                retry: _refresh,
              );
            }
            final data = snapshot.data!;
            final requests = rows(data['requests']);
            final blocked = rows(data['blocked']);
            final results = [
              for (final kind in _DiscoveryKind.values)
                for (final item in rows(data[kind.name]))
                  (kind: kind, item: item),
            ];
            if (_query.isNotEmpty) {
              results.sort((a, b) {
                final rank = number(b.item['rank'])
                    .compareTo(number(a.item['rank']));
                if (rank != 0) return rank;
                final aLabel =
                    a.item['title'] ?? a.item['caption'] ?? a.item['name'];
                final bLabel =
                    b.item['title'] ?? b.item['caption'] ?? b.item['name'];
                return '$aLabel'.toLowerCase().compareTo(
                  '$bLabel'.toLowerCase(),
                );
              });
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (requests.isNotEmpty) ...[
                  Text(
                    'Follow requests',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final person in requests)
                    Card(
                      child: ListTile(
                        title: Text(person['name'] as String),
                        subtitle: Text('@${person['handle']}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Approve follow request',
                              onPressed: _working.contains(person['id'])
                                  ? null
                                  : () => _update('approve_follow', person),
                              icon: const Icon(Icons.check),
                            ),
                            IconButton(
                              tooltip: 'Decline follow request',
                              onPressed: _working.contains(person['id'])
                                  ? null
                                  : () => _update('decline_follow', person),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                ],
                Text(
                  _query.isEmpty ? 'Discover people' : 'Search results',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (results.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Try a name, muscle, equipment, or part of a word.',
                    ),
                  ),
                for (final result in results)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _discoveryTile(result.kind, result.item),
                  ),
                if (blocked.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Blocked accounts',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final person in blocked)
                    ListTile(
                      title: Text('@${person['handle']}'),
                      trailing: TextButton(
                        onPressed: _working.contains(person['id'])
                            ? null
                            : () => _update('unblock', person),
                        child: const Text('Unblock'),
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      ],
    ),
  );
}
