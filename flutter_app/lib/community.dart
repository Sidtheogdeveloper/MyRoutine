import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import 'cloud_account.dart';
import 'cloud_service.dart';
import 'community_challenge.dart';
import 'community_gym.dart';
import 'community_notifications.dart';
import 'community_social.dart';
import 'community_style.dart';
import 'models.dart';
import 'store.dart';

const communityEnabled = bool.fromEnvironment('MYROUTINE_COMMUNITY');

class CommunityScreen extends StatefulWidget {
  const CommunityScreen({
    required this.cloud,
    required this.store,
    required this.startWorkout,
    this.initialTab = 0,
    this.onSectionChanged,
    super.key,
  });

  final CloudService cloud;
  final RoutineStore store;
  final Future<void> Function(String, List<Json>) startWorkout;
  final int initialTab;
  final VoidCallback? onSectionChanged;

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen>
    with WidgetsBindingObserver {
  Json? _state;
  String? _error;
  String? _subject;
  bool _loading = false;
  bool _online = false;
  int _request = 0;
  final _notificationUpdates = CommunityNotificationUpdates();
  StreamSubscription<void>? _notificationSubscription;
  Timer? _notificationRefresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.cloud.addListener(_accountChanged);
    _subject = _verifiedSubject;
    _online = widget.cloud.online;
    _notificationSubscription = _notificationUpdates.stream.listen((_) {
      _notificationRefresh?.cancel();
      _notificationRefresh = Timer(const Duration(milliseconds: 150), () {
        if (mounted) unawaited(_reload(notify: true));
      });
    });
    _watchNotifications();
    unawaited(_reload());
  }

  String? get _verifiedSubject =>
      widget.cloud.verified && !widget.cloud.recoveryRequired
      ? widget.cloud.user?.id
      : null;

  void _accountChanged() {
    final subject = _verifiedSubject;
    final online = widget.cloud.online;
    if (subject == _subject && online == _online) return;
    _notificationRefresh?.cancel();
    setState(() {
      _online = online;
      if (subject != _subject) {
        _request++;
        _subject = subject;
        _state = null;
        _error = null;
        _loading = false;
      }
    });
    _watchNotifications();
    if (online && subject != null) unawaited(_reload());
  }

  void _watchNotifications() {
    if (_online && _subject != null && widget.cloud.configured) {
      _notificationUpdates.watch(Supabase.instance.client, _subject);
    } else {
      _notificationRefresh?.cancel();
      _notificationUpdates.watch(null, null);
    }
  }

  Future<void> _reload({bool notify = false}) async {
    if (_subject == null || !widget.cloud.online) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = await widget.cloud.communityAction('state');
      if (mounted && request == _request) {
        final previous = _state;
        setState(() => _state = state);
        if (notify &&
            previous != null &&
            integer(state['notification_unread_count']) >
                integer(previous['notification_unread_count']) &&
            ModalRoute.of(context)?.isCurrent == true) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: const Text('New Community notification'),
              action: SnackBarAction(
                label: 'View',
                onPressed: () async {
                  await openCommunityNotifications(
                    context,
                    widget.cloud.communityAction,
                    widget.store,
                    actor: _subject,
                    changes: _notificationUpdates.stream,
                  );
                  if (mounted) await _reload();
                },
              ),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _error = cloudError(error));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) unawaited(_reload());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.cloud.removeListener(_accountChanged);
    _notificationRefresh?.cancel();
    unawaited(_notificationSubscription?.cancel());
    _notificationUpdates.dispose();
    super.dispose();
  }

  Future<void> _editProfile() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => CommunityProfileEditor(
        action: widget.cloud.communityAction,
        profile: _state?['profile'] as Json?,
        initialName: widget.store.profile?['name'] as String? ?? '',
      ),
    );
    if (mounted && changed == true) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final subject = _subject;
    final profile = state?['profile'];
    final colors = Theme.of(context).colorScheme;
    if (subject != null &&
        state != null &&
        (profile != null || state['reviewer'] == true) &&
        _online) {
      return DefaultTabController(
        key: ValueKey(subject),
        length: 4,
        initialIndex: widget.initialTab,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Community'),
            titleTextStyle: communityTitleStyle(context),
            actions: [
              IconButton(
                onPressed: _loading ? null : _reload,
                tooltip: 'Refresh community',
                icon: const Icon(Icons.refresh),
              ),
              if (profile != null)
                IconButton(
                  onPressed: _editProfile,
                  tooltip: 'Edit community profile',
                  icon: const Icon(Icons.manage_accounts_outlined),
                ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(62),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    padding: const EdgeInsets.all(3),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                    indicatorSize: TabBarIndicatorSize.tab,
                    indicator: ShapeDecoration(
                      color: colors.primaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    labelColor: colors.onPrimaryContainer,
                    labelStyle: const TextStyle(fontWeight: FontWeight.w800),
                    unselectedLabelColor: colors.onSurfaceVariant,
                    unselectedLabelStyle: const TextStyle(
                      fontWeight: FontWeight.w600,
                    ),
                    dividerHeight: 0,
                    onTap: (_) => widget.onSectionChanged?.call(),
                    tabs: const [
                      Tab(height: 48, text: 'Social'),
                      Tab(height: 48, text: 'My Gym'),
                      Tab(height: 48, text: 'Challenges'),
                      Tab(height: 48, text: 'Profile'),
                    ],
                  ),
                ),
              ),
            ),
          ),
          body: Column(
            children: [
              if (_loading) const LinearProgressIndicator(),
              if (_error case final String problem)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(problem),
                ),
              Expanded(
                child: TabBarView(
                  children: [
                    if (profile == null)
                      Center(
                        child: FilledButton(
                          onPressed: _editProfile,
                          child: const Text('Create community profile'),
                        ),
                      )
                    else
                      Builder(
                        builder: (tabContext) => CommunitySocial(
                          action: widget.cloud.communityAction,
                          state: state,
                          store: widget.store,
                          reload: _reload,
                          onSectionChanged: widget.onSectionChanged,
                          notificationChanges: _notificationUpdates.stream,
                          showProfile: () {
                            widget.onSectionChanged?.call();
                            DefaultTabController.of(tabContext).animateTo(3);
                          },
                        ),
                      ),
                    CommunityGym(
                      action: widget.cloud.communityAction,
                      state: state,
                      subject: subject,
                      store: widget.store,
                      reload: _reload,
                      startWorkout: widget.startWorkout,
                    ),
                    if (profile == null)
                      const Center(
                        child: Text(
                          'Create a profile on the Social tab to enter challenges.',
                        ),
                      )
                    else
                      CommunityChallenges(
                        action: widget.cloud.communityAction,
                        state: state,
                        subject: subject,
                        reload: _reload,
                      ),
                    if (profile == null)
                      Center(
                        child: FilledButton(
                          onPressed: _editProfile,
                          child: const Text('Create community profile'),
                        ),
                      )
                    else
                      CommunitySocial(
                        action: widget.cloud.communityAction,
                        state: state,
                        store: widget.store,
                        reload: _reload,
                        profileOnly: true,
                        onSectionChanged: widget.onSectionChanged,
                        notificationChanges: _notificationUpdates.stream,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Community'),
        titleTextStyle: communityTitleStyle(context),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: CommunitySurface(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_loading) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: CommunityIconTile(
                          !_online && subject != null
                              ? Icons.wifi_off
                              : Icons.groups_outlined,
                          size: 48,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (subject == null) ...[
                      const Text(
                        'Sign in with a verified MyRoutine account to join Community.',
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                CloudAccountScreen(cloud: widget.cloud),
                          ),
                        ),
                        child: const Text('Open account'),
                      ),
                    ] else if (!_online)
                      const Text(
                        'Connect to the internet to open Community. Your saved gym routines are in Train.',
                      )
                    else if (_loading)
                      const Center(child: CircularProgressIndicator())
                    else if (_error case final String problem) ...[
                      Text(problem),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _reload,
                        child: const Text('Try again'),
                      ),
                    ] else ...[
                      const Text(
                        'Choose a display name and handle to join gyms, follow friends, and enter challenges.',
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _editProfile,
                        child: const Text('Create community profile'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
