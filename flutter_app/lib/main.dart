import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

import 'models.dart';
import 'achievements.dart';
import 'ai_features.dart';
import 'assistant_routine.dart';
import 'coach_model.dart';
import 'community.dart';
import 'community_gym.dart';
import 'community_push.dart';
import 'community_social.dart';
import 'workout_ai.dart';
import 'online_workout_ai.dart';
import 'cloud_account.dart';
import 'cloud_service.dart';
import 'welcome.dart';
import 'onboarding_style.dart';
import 'store.dart';
import 'theme.dart';
import 'workout.dart';
import 'workout_live.dart';
import 'planning.dart';
import 'templates.dart';
import 'cardio.dart';
import 'cardio_tracker.dart';
import 'feature_screens.dart';
import 'feature_tour.dart';
import 'progress.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = RoutineStore();
  try {
    await store.load();
    runApp(RoutineApp(store: store));
  } catch (e) {
    runApp(
      MaterialApp(
        theme: routineTheme(),
        home: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'MyRoutine could not open your data. Your stored data has not been erased.\n\n$e',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RoutineApp extends StatefulWidget {
  final RoutineStore store;
  const RoutineApp({super.key, required this.store});
  @override
  State<RoutineApp> createState() => _RoutineAppState();
}

class _RoutineAppState extends State<RoutineApp> with WidgetsBindingObserver {
  late final cloud = CloudService(widget.store);
  late final _communityPush = CommunityPush(cloud);
  final _workoutLive = WorkoutLive();
  RoutineStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.addListener(_draftChanged);
    _draftChanged();
    unawaited(cloud.init());
    if (communityEnabled) unawaited(_communityPush.start());
  }

  void _draftChanged() => unawaited(_syncWorkoutLive());

  Future<void> _syncWorkoutLive({bool refresh = false}) async {
    try {
      await store.flushWrites();
    } catch (_) {
      return;
    }
    if (mounted) await _workoutLive.sync(store.draft, refresh: refresh);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncWorkoutLive(refresh: true));
      if (communityEnabled) _communityPush.refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_draftChanged);
    if (communityEnabled) _communityPush.dispose();
    cloud.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => MaterialApp(
      title: glassPreview ? 'MyRoutine Glass' : 'MyRoutine',
      debugShowCheckedModeBanner: false,
      theme: routineTheme(Brightness.light),
      darkTheme: routineTheme(),
      themeMode: routineThemeMode(store.data['appearance']),
      builder: (context, child) => WorkoutAiScope(cloud: cloud, child: child!),
      home: ListenableBuilder(
        listenable: cloud,
        builder: (context, _) => cloud.recoveryRequired
            ? CloudAccountScreen(cloud: cloud)
            : store.profile == null
            ? WelcomeScreen(
                cloud: cloud,
                onProfile: () => editProfile(context, store, startTour: true),
              )
            : Hub(
                store: store,
                cloud: cloud,
                communityPush: communityEnabled ? _communityPush : null,
              ),
      ),
    ),
  );
}

Future<void> editProfile(
  BuildContext context,
  RoutineStore store, {
  bool startTour = false,
}) async {
  final p = store.profile ?? {};
  final name = TextEditingController(text: p['name'] ?? '');
  final age = TextEditingController(text: '${p['age'] ?? ''}');
  final height = TextEditingController(text: '${p['heightCm'] ?? ''}');
  final weight = TextEditingController(
    text: p['weightKg'] == null
        ? ''
        : store.displayWeight(number(p['weightKg'])).toStringAsFixed(1),
  );
  final fat = TextEditingController(
    text: number(p['bodyFatPercentage'], -1) < 0
        ? ''
        : '${p['bodyFatPercentage']}',
  );
  var gender = '${p['gender'] ?? 'Prefer not to say'}';
  final key = GlobalKey<FormState>();
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Athlete profile'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Form(
              key: key,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Name'),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Enter your name'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  for (final field in [
                    (age, 'Age', 1.0, 120.0),
                    (height, 'Height (cm)', 30.0, 300.0),
                    (
                      weight,
                      'Bodyweight (${store.unit})',
                      1.0,
                      store.displayWeight(500),
                    ),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        controller: field.$1,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(labelText: field.$2),
                        validator: (v) {
                          final n = double.tryParse(v ?? '');
                          return n == null ||
                                  !n.isFinite ||
                                  n < field.$3 ||
                                  n > field.$4 ||
                                  (field.$1 == age && n != n.roundToDouble())
                              ? 'Enter a valid ${field.$2.toLowerCase()}'
                              : null;
                        },
                      ),
                    ),
                  DropdownButtonFormField<String>(
                    initialValue: gender,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Gender'),
                    items: ['Male', 'Female', 'Other', 'Prefer not to say']
                        .map(
                          (s) => DropdownMenuItem(
                            value: s,
                            child: Text(
                              s,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => set(() => gender = v!),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: fat,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Body fat % (optional)',
                    ),
                    validator: (v) {
                      if (v == null || v.isEmpty) return null;
                      final n = double.tryParse(v);
                      return n == null || !n.isFinite || n <= 0 || n > 75
                          ? 'Enter a percentage between 0 and 75'
                          : null;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (store.profile != null)
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
          FilledButton(
            onPressed: () async {
              if (!key.currentState!.validate()) return;
              try {
                await store.saveProfile({
                  'name': name.text.trim(),
                  'age': int.parse(age.text),
                  'gender': gender,
                  'heightCm': double.parse(height.text),
                  'weightKg': store.storedWeight(double.parse(weight.text)),
                  'bodyFatPercentage': fat.text.isEmpty
                      ? -1
                      : double.parse(fat.text),
                }, startTour: startTour);
                if (c.mounted) Navigator.pop(c);
              } catch (e) {
                if (c.mounted) message(c, 'Could not save profile: $e');
              }
            },
            child: const Text('Save profile'),
          ),
        ],
      ),
    ),
  );
  await navigator.push(route);
  await route.completed;
  for (final controller in [name, age, height, weight, fat]) {
    controller.dispose();
  }
}

class Hub extends StatefulWidget {
  final RoutineStore store;
  final CloudService cloud;
  final CommunityPush? communityPush;
  const Hub({
    super.key,
    required this.store,
    required this.cloud,
    this.communityPush,
  });
  @override
  State<Hub> createState() => _HubState();
}

enum _HubTab { home, train, progress, community, you }

class _HubState extends State<Hub> {
  static const _destinations = [
    _HubTab.home,
    _HubTab.train,
    _HubTab.progress,
    if (communityEnabled) _HubTab.community,
    _HubTab.you,
  ];
  _HubTab _tab = _HubTab.home;
  bool _showCardio = false;
  bool _communityNavigationHidden = false;
  bool _openingCommunityNotification = false;
  bool? _pendingCommunityNavigation;
  static final _tourSteps = FeatureTourStep.values
      .where((step) => communityEnabled || !step.requiresCommunity)
      .toList(growable: false);
  int? _tourIndex;
  bool _endingTour = false;
  TourArea? get _tourArea =>
      _tourIndex == null ? null : _tourSteps[_tourIndex!].area;
  int get _tourCommunityTab => switch (_tourArea) {
    TourArea.gym => 1,
    TourArea.challenges => 2,
    _ => 0,
  };
  RoutineStore get s => widget.store;
  late final CardioTracker cardio;
  final coachModel = CoachModel();
  CloudService get cloud => widget.cloud;

  void _goToTourStep(int index) {
    final area = _tourSteps[index].area;
    setState(() {
      _tourIndex = index;
      _tab = switch (area) {
        TourArea.home => _HubTab.home,
        TourArea.strength || TourArea.cardio => _HubTab.train,
        TourArea.progress || TourArea.quests => _HubTab.progress,
        TourArea.social ||
        TourArea.gym ||
        TourArea.challenges => _HubTab.community,
        TourArea.you => _HubTab.you,
      };
      _showCardio = area == TourArea.cardio;
      _communityNavigationHidden = false;
      _pendingCommunityNavigation = null;
    });
  }

  Future<void> _finishTour() async {
    if (_endingTour) return;
    setState(() => _endingTour = true);
    try {
      await s.finishFeatureTour();
      if (!mounted) return;
      setState(() {
        _tourIndex = null;
        _tab = _HubTab.home;
        _showCardio = false;
        _endingTour = false;
      });
      _handleCommunityNotification();
    } catch (_) {
      if (!mounted) return;
      setState(() => _endingTour = false);
      message(context, 'Could not save your tour preference. Try again.');
    }
  }

  Widget _tourLayout(Widget content) {
    final index = _tourIndex;
    if (index == null) return content;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Expanded(
            child: ExcludeFocus(
              child: ExcludeSemantics(child: IgnorePointer(child: content)),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .75),
            child: FeatureTourPanel(
              step: _tourSteps[index],
              index: index,
              total: _tourSteps.length,
              onSkip: _endingTour ? null : _finishTour,
              onBack: _endingTour || index == 0
                  ? null
                  : () => _goToTourStep(index - 1),
              onNext: _endingTour
                  ? null
                  : index + 1 == _tourSteps.length
                  ? _finishTour
                  : () => _goToTourStep(index + 1),
            ),
          ),
        ],
      ),
    );
  }

  void _selectDestination(int index) {
    setState(() {
      _tab = _destinations[index];
      _communityNavigationHidden = false;
      _pendingCommunityNavigation = null;
    });
  }

  void _openCardio() {
    if (!mounted || _tourIndex != null) return;
    setState(() {
      _tab = _HubTab.train;
      _showCardio = true;
      _communityNavigationHidden = false;
      _pendingCommunityNavigation = null;
    });
  }

  void _showCommunityNavigation() {
    _pendingCommunityNavigation = null;
    if (_communityNavigationHidden) {
      setState(() => _communityNavigationHidden = false);
    }
  }

  bool _onCommunityScroll(ScrollNotification notification) {
    if (_tourIndex != null) return false;
    final metrics = notification.metrics;
    final axis = metrics.axis;
    bool? hide;
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      hide =
          axis == Axis.vertical &&
          notification.direction == ScrollDirection.reverse &&
          metrics.maxScrollExtent > metrics.minScrollExtent &&
          metrics.pixels >= metrics.minScrollExtent;
    } else if (notification is ScrollUpdateNotification &&
        axis == Axis.vertical &&
        metrics.pixels <= metrics.minScrollExtent) {
      hide = false;
    }
    if (hide == null ||
        hide == (_pendingCommunityNavigation ?? _communityNavigationHidden)) {
      return false;
    }
    final scheduled = _pendingCommunityNavigation != null;
    _pendingCommunityNavigation = hide;
    if (!scheduled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final next = _pendingCommunityNavigation;
        _pendingCommunityNavigation = null;
        if (mounted &&
            _tab == _HubTab.community &&
            next != null &&
            next != _communityNavigationHidden) {
          setState(() => _communityNavigationHidden = next);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    return false;
  }

  Widget gymTile() => Panel(
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.fitness_center),
      title: const Text('My Gym'),
      subtitle: const Text('Gym membership and trainer routines'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => CommunityScreen(
            cloud: cloud,
            store: s,
            initialTab: 1,
            startWorkout: (name, entries) => launch(name, s.prepare(entries)),
          ),
        ),
      ),
    ),
  );

  void openCloudAccount() {
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => CloudAccountScreen(cloud: cloud)),
    );
  }

  void openWorkoutSearch({bool journal = false}) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            WorkoutSearchScreen(store: s, open: details, journal: journal),
      ),
    );
  }

  void openHistoryAi() {
    unawaited(coachModel.refresh());
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Workout assistant')),
          body: _editionBackground(
            ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (glassEdition)
                  const GlassSurface(
                    highlighted: true,
                    padding: EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Icon(Icons.auto_awesome_rounded, size: 30),
                        SizedBox(height: 10),
                        Text(
                          'MyRoutine AI',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Ask about your training or build a workout.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                if (glassEdition) const SizedBox(height: 14),
                if (coachModel.supported)
                  ListenableBuilder(
                    listenable: coachModel,
                    builder: (_, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (coachModel.downloading) ...[
                          Text(
                            coachModel.progress == 1
                                ? 'Verifying model…'
                                : 'Downloading model · ${(coachModel.progress * 100).round()}%',
                          ),
                          LinearProgressIndicator(value: coachModel.progress),
                          TextButton(
                            onPressed: coachModel.cancelDownload,
                            child: const Text('Cancel download'),
                          ),
                        ] else if (!coachModel.ready)
                          TextButton.icon(
                            onPressed: coachModel.download,
                            icon: const Icon(Icons.download_outlined),
                            label: const Text(
                              'Download offline model · 1.12 GB',
                            ),
                          )
                        else
                          const Text('Offline language model ready'),
                        if (coachModel.problem case final String problem)
                          Text(problem),
                      ],
                    ),
                  ),
                AiAction(
                  title: 'Ask',
                  typed: true,
                  showPromptBubble: glassEdition,
                  queryLabel: 'Ask about training',
                  queryHint: 'Build a 20-minute core routine',
                  extra: const Text(
                    'Ask a training question, build a routine, or review a workout.',
                  ),
                  answer: (text) async {
                    final now = DateTime.now();
                    var intent = coachIntent(text);
                    if (intent == null &&
                        !coachKnowledgeQuestion(text) &&
                        RegExp(
                          r'\b(logged|recorded|heaviest|personal record|training days|sessions last)\b',
                          caseSensitive: false,
                        ).hasMatch(text)) {
                      intent = 'history';
                    }
                    var interpreted = text;
                    String? modelNote;
                    String? chosenActivity;
                    OnlineAiReply? online;
                    if (intent == null) {
                      online = await requestWorkoutAi(context, 'intent', {
                        'text': text,
                      });
                      if (!mounted) {
                        return {'clarify': 'The assistant was closed.'};
                      }
                      modelNote = online.note;
                      final value = online.value;
                      if (value?['text'] case final String modelText) {
                        switch (value?['tool']) {
                          case 'answer':
                            if (RegExp(
                              r'\b(logged|yesterday|last week|last month|my (?:last|latest|recent|heaviest))\b',
                              caseSensitive: false,
                            ).hasMatch(text)) {
                              break;
                            }
                            return {'coach': 'answer', 'finding': modelText};
                          case 'clarify':
                            return {'clarify': modelText};
                          case 'weekly' ||
                              'cardio' ||
                              'routine' ||
                              'history' ||
                              'createRoutine':
                            intent = value!['tool'] as String;
                            interpreted = modelText;
                            chosenActivity = value['activity'] as String?;
                        }
                      }
                    }
                    if (intent == null &&
                        online?.value == null &&
                        coachModel.ready) {
                      try {
                        final weekly = weeklyAiData(s, now);
                        final result = await coachModel.interpret(
                          text,
                          {
                            'today': dateKey(now),
                            'thisWeek': weekly['current'],
                            'previousWeekSameDays': weekly['previous'],
                            'recentSessions': [
                              for (final w in s.workouts.take(8))
                                {
                                  'date': dateKey(
                                    DateTime.fromMillisecondsSinceEpoch(
                                      integer(w['date']),
                                    ),
                                  ),
                                  'name': (w['name'] as String? ?? '')
                                      .characters
                                      .take(60)
                                      .toString(),
                                  'minutes': (integer(w['duration']) / 60)
                                      .round(),
                                  if (w['cardio'] case final Map track) ...{
                                    'activity': track['activity'],
                                    'distanceMeters': track['distanceMeters'],
                                  } else ...{
                                    'completedSets': setCount(w),
                                    'volumeKg': volume(w).round(),
                                  },
                                },
                            ],
                          },
                          explanation:
                              intent == null && coachKnowledgeQuestion(text),
                        );
                        if (!mounted) {
                          return {'clarify': 'The assistant was closed.'};
                        }
                        if (result != null) {
                          final modelText = (result['text'] as String).trim();
                          if (result['tool'] == 'answer' && intent == null) {
                            return {'coach': 'answer', 'finding': modelText};
                          }
                          if ([
                            'weekly',
                            'cardio',
                            'routine',
                            'history',
                          ].contains(result['tool'])) {
                            intent ??= result['tool'] as String;
                            if (intent == 'history') interpreted = modelText;
                          }
                        }
                      } catch (_) {
                        modelNote = 'The offline model could not answer this request. Here’s the built-in assistant’s result.';
                      }
                    }
                    switch (intent) {
                      case 'createRoutine':
                        return {
                          'coach': 'createRoutine',
                          'request': text,
                          ...await createAssistantRoutine(context, s, text),
                        };
                      case 'weekly':
                        return {
                          'coach': 'weekly',
                          ...await workoutAdviceOnline(context, 'weekly', {
                            ...weeklyAiData(s, now),
                            'text': text,
                          }),
                        };
                      case 'cardio':
                        final request = interpreted.toLowerCase();
                        final activity =
                            chosenActivity ??
                            (RegExp(r'\b(run|runs|running|jog|jogging)\b')
                                    .hasMatch(request)
                                ? 'Running'
                                : RegExp(
                                    r'\b(ride|rides|cycling|bike|biking)\b',
                                  ).hasMatch(request)
                                ? 'Cycling'
                                : RegExp(r'\b(walk|walking)\b')
                                      .hasMatch(request)
                                ? 'Walking'
                                : RegExp(r'\b(hike|hiking)\b').hasMatch(request)
                                ? 'Hiking'
                                : null);
                        final workout = s.workouts
                            .where(
                              (w) =>
                                  w['cardio'] is Map &&
                                  (activity == null ||
                                      w['cardio']['activity'] == activity),
                            )
                            .firstOrNull;
                        if (workout == null) {
                          return {
                            'clarify': 'Save a GPS session for this activity to see a recap.',
                          };
                        }
                        return {
                          'coach': 'cardio',
                          ...await workoutAdviceOnline(context, 'cardio', {
                            ...cardioAiData(s, workout),
                            'text': text,
                          }),
                        };
                      case 'routine':
                        final routine = s.routine(now.weekday);
                        if (routine == null ||
                            routine['rest'] == true ||
                            rows(routine['entries']).isEmpty) {
                          return {
                            'clarify': 'There’s no workout planned today. Open a routine in Train to adapt it.',
                          };
                        }
                        return {
                          'coach': 'routine',
                          'request': text,
                          'routine': routine,
                        };
                      default:
                        Json historyInput(String question) => {
                          'text': question,
                          'choices': aiChoices(
                            s.workouts.expand((w) => rows(w['entries'])),
                          ),
                          'today': dateKey(now),
                          'unit': s.unit,
                        };
                        var answer = online?.note != null
                            ? workoutAdvice(
                                'history',
                                historyInput(interpreted),
                              )
                            : await workoutAdviceOnline(
                                context,
                                'history',
                                historyInput(interpreted),
                              );
                        if (answer['clarify'] != null && interpreted != text) {
                          final original = workoutAdvice(
                            'history',
                            historyInput(text),
                          );
                          if (original['clarify'] == null) answer = original;
                        }
                        return {
                          ...answer,
                          if (answer['aiNote'] == null) 'aiNote': ?modelNote,
                        };
                    }
                  },
                  result: (value) {
                    if (value['coach'] == 'createRoutine') {
                      return AssistantRoutineResult(
                        key: ObjectKey(value),
                        store: s,
                        response: value,
                        request: value['request'] as String,
                      );
                    }
                    if (value['coach'] == 'weekly') {
                      return weeklyCoachResult(context, s, value);
                    }
                    if (value['coach'] == 'cardio' ||
                        value['coach'] == 'answer') {
                      return aiNarrative(value);
                    }
                    if (value['coach'] == 'routine') {
                      final routine = value['routine'] as Json;
                      return FilledButton.tonal(
                        onPressed: () async {
                          final entries = await previewRoutineAdaptation(
                            context,
                            s,
                            rows(routine['entries']),
                            today: true,
                            request: value['request'] as String,
                          );
                          if (!mounted || entries == null) return;
                          await launch(routine['name'] as String, entries);
                        },
                        child: const Text('Review today’s adaptation'),
                      );
                    }
                    try {
                      final result = queryWorkoutHistory(s, value);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(result.answer),
                          ...result.matches
                              .take(20)
                              .map(
                                (w) => ListTile(
                                  title: Text('${w['name']}'),
                                  subtitle: Text(dateLabel(integer(w['date']))),
                                  onTap: () => details(w),
                                ),
                              ),
                        ],
                      );
                    } on FormatException catch (e) {
                      return Text(e.message);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    if (s.featureTourPending) _tourIndex = 0;
    cardio = CardioTracker(s, onOpen: _openCardio);
    widget.communityPush?.addListener(_handleCommunityNotification);
    _handleCommunityNotification();
  }

  void _handleCommunityNotification() {
    if (_tourIndex != null) return;
    final foregroundId = widget.communityPush?.takeForegroundNotification();
    if (foregroundId != null && _tab != _HubTab.community) {
      final actor = cloud.user?.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || cloud.user?.id != actor || _tab == _HubTab.community) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('You have new Community activity.'),
            action: SnackBarAction(
              label: 'Open',
              onPressed: () {
                if (mounted && cloud.user?.id == actor) {
                  _openCommunityPush(foregroundId);
                }
              },
            ),
          ),
        );
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    if (_openingCommunityNotification || cloud.user == null) return;
    final id = widget.communityPush?.takePendingNotification();
    if (id != null) _openCommunityPush(id);
  }

  void _openCommunityPush(String id) {
    if (_openingCommunityNotification || !cloud.verified || !cloud.online) {
      return;
    }
    final actor = cloud.user?.id;
    _openingCommunityNotification = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted && cloud.user?.id == actor && cloud.verified) {
          await openCommunityNotifications(
            context,
            cloud.communityAction,
            s,
            notificationId: id,
            actor: actor,
          );
        }
      } finally {
        _openingCommunityNotification = false;
        if (mounted) _handleCommunityNotification();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    widget.communityPush?.removeListener(_handleCommunityNotification);
    cardio.dispose();
    coachModel.dispose();
    super.dispose();
  }

  Widget _editionBackground(Widget child) =>
      glassEdition ? GlassBackdrop(child: child) : child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: _tab == _HubTab.community
        ? null
        : AppBar(
            title: const RoutineWordmark(),
            actions: [
              ListenableBuilder(
                listenable: cloud,
                builder: (context, _) => IconButton(
                  tooltip: cloud.user == null
                      ? 'Sign in or create an account'
                      : 'MyRoutine account',
                  onPressed: _tourIndex == null ? openCloudAccount : null,
                  icon: Icon(
                    cloud.user == null
                        ? Icons.person_outline
                        : Icons.account_circle,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Workout assistant',
                onPressed: _tourIndex == null ? openHistoryAi : null,
                icon: const Icon(Icons.auto_awesome_outlined),
              ),
              IconButton(
                tooltip: 'Search workouts',
                icon: const Icon(Icons.search),
                onPressed: _tourIndex == null ? openWorkoutSearch : null,
              ),
              IconButton(
                tooltip: 'Calendar',
                icon: const Icon(Icons.calendar_month_outlined),
                onPressed: _tourIndex == null ? calendar : null,
              ),
            ],
          ),
    body: _editionBackground(
      _tourLayout(switch (_tab) {
        _HubTab.train => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.fitness_center),
                    label: Text('Strength'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.directions_run),
                    label: Text('Cardio'),
                  ),
                ],
                selected: {_showCardio},
                onSelectionChanged: (value) =>
                    setState(() => _showCardio = value.single),
              ),
            ),
            Expanded(
              child: _showCardio
                  ? CardioPage(tracker: cardio, openDetails: details)
                  : ListenableBuilder(
                      listenable: s,
                      builder: (context, _) =>
                          _dashboardList('strength', train()),
                    ),
            ),
          ],
        ),
        _HubTab.progress => DefaultTabController(
          key: ValueKey(_tourArea == TourArea.quests),
          length: 2,
          initialIndex: _tourArea == TourArea.quests ? 1 : 0,
          child: Column(
            children: [
              const TabBar(
                tabs: [
                  Tab(text: 'Overview'),
                  Tab(text: 'Quests'),
                ],
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: s,
                  builder: (context, _) => TabBarView(
                    children: [
                      ProgressDashboard(
                        store: s,
                        openWorkout: details,
                        openExercise: exerciseHistory,
                        pickExercise: pickProgressExercise,
                        openJournal: () => openWorkoutSearch(journal: true),
                      ),
                      _dashboardList('quests', quests()),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        _HubTab.community => NotificationListener<ScrollNotification>(
          onNotification: _onCommunityScroll,
          child: CommunityScreen(
            key: ValueKey(_tourCommunityTab),
            cloud: cloud,
            store: s,
            initialTab: _tourCommunityTab,
            onSectionChanged: _showCommunityNavigation,
            startWorkout: (name, entries) => launch(name, s.prepare(entries)),
          ),
        ),
        _ => ListenableBuilder(
          listenable: s,
          builder: (context, _) =>
              _dashboardList(_tab, _tab == _HubTab.home ? home() : athlete()),
        ),
      }),
    ),
    bottomNavigationBar: ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: _tab == _HubTab.community && _communityNavigationHidden
            ? 0
            : 1,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
        child: ExcludeSemantics(
          excluding: _tab == _HubTab.community && _communityNavigationHidden,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.colors.outlineVariant),
              ),
            ),
            child: NavigationBar(
              labelBehavior: MediaQuery.textScalerOf(context).scale(11) > 16
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              selectedIndex: _destinations.indexOf(_tab),
              onDestinationSelected: _tourIndex == null
                  ? _selectDestination
                  : null,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.fitness_center),
                  label: 'Train',
                ),
                NavigationDestination(
                  icon: Icon(Icons.insights),
                  label: 'Progress',
                ),
                if (communityEnabled)
                  NavigationDestination(
                    icon: Icon(Icons.groups_outlined),
                    selectedIcon: Icon(Icons.groups),
                    label: 'Community',
                  ),
                NavigationDestination(
                  icon: Icon(Icons.person_outline),
                  label: 'You',
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _dashboardList(Object key, List<Widget> children) => ListView(
    key: PageStorageKey(key),
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
    children: children,
  );
  Widget metric(String label, String value, Color color) => Expanded(
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          Text(label, style: TextStyle(color: context.subtle, fontSize: 12)),
        ],
      ),
    ),
  );
  Future<void> launch(
    String name,
    List<Json> entries, {
    bool resume = false,
  }) async {
    if (!resume &&
        s.draft != null &&
        !await confirm(
          context,
          'Replace unfinished session?',
          'Your saved draft will be replaced by this workout.',
          action: 'Replace',
        )) {
      return;
    }
    if (!resume) await s.start(name, entries);
    if (resume) await s.reconcileRest();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WorkoutScreen(store: s)),
    );
    if (mounted) setState(() {});
  }

  Widget _workoutLead(Json? routine) {
    final draft = s.draft;
    final planned = routine != null && routine['rest'] != true;
    final entries = rows(routine?['entries']);
    final cardioFirst = cardio.running || (cardio.hasSession && draft == null);
    final (title, action, VoidCallback open) = switch ((cardioFirst, draft)) {
      (true, _) => (
        '${cardio.selectedActivity} session',
        cardio.running ? 'View active cardio' : 'Resume cardio',
        _openCardio,
      ),
      (_, final Json saved) => (
        '${saved['name']}',
        'Resume workout',
        () => launch('', [], resume: true),
      ),
      _ => (
        planned
            ? '${routine['name']}'
            : routine?['rest'] == true
            ? 'Recovery day'
            : 'Ready to train?',
        planned ? 'Start today’s workout' : 'Start freestyle',
        () => launch(
          planned ? '${routine['name']}' : 'Freestyle session',
          planned ? prepare(entries) : [],
        ),
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: navy,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: Image.asset(
                  trainingHeroAsset,
                  fit: BoxFit.cover,
                  alignment: const Alignment(.4, -.22),
                  cacheWidth: 850,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: glassEdition
                          ? const [
                              Color(0xFF11101A),
                              Color(0xD92D2544),
                              Color(0x8F6B5287),
                            ]
                          : const [navy, Color(0xDD0B1222), Color(0x920E2260)],
                      stops: [0, .62, 1],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft != null || cardioFirst ? 'YOUR SESSION' : 'TODAY',
                      style: const TextStyle(
                        color: Color(0xFFB9C9FF),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 33,
                        height: 1.05,
                        letterSpacing: -1.1,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (planned && draft == null && !cardioFirst)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${entries.length} exercises planned',
                          style: const TextStyle(color: Color(0xFFDAE3FF)),
                        ),
                      ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: glassEdition
                            ? const Color(0xFFE5D8FF)
                            : electricBlue,
                        foregroundColor: glassEdition
                            ? const Color(0xFF211931)
                            : Colors.white,
                      ),
                      onPressed: open,
                      icon: Icon(
                        cardioFirst ? Icons.directions_run : Icons.play_arrow,
                      ),
                      label: Text(action),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (!cardioFirst)
              OutlinedButton.icon(
                onPressed: _openCardio,
                icon: const Icon(Icons.directions_run),
                label: Text(cardio.hasSession ? 'Open Cardio' : 'Start Cardio'),
              ),
            if (cardioFirst && draft != null)
              OutlinedButton.icon(
                onPressed: () => launch('', [], resume: true),
                icon: const Icon(Icons.fitness_center),
                label: const Text('Resume workout'),
              ),
            if (planned && entries.isNotEmpty && draft == null && !cardioFirst)
              TextButton.icon(
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Adapt today’s workout'),
                onPressed: () async {
                  final adapted = await previewRoutineAdaptation(
                    context,
                    s,
                    entries,
                    today: true,
                  );
                  if (!mounted || adapted == null) return;
                  await launch(routine['name'] as String, adapted);
                },
              ),
          ],
        ),
      ],
    );
  }

  List<Widget> home() {
    final stats = s.stats,
        today = DateTime.now(),
        routine = s.routine(DateTime.now().weekday);
    final water = integer((s.data['water'] as Map)[dateKey(today)]);
    return [
      PageHeading(
        'Hey, ${s.profile?['name']}.',
        dateLabel(today.millisecondsSinceEpoch),
      ),
      if (glassEdition) ...[
        _glassWeek(today, stats),
        const SizedBox(height: 14),
      ],
      ListenableBuilder(
        listenable: cardio,
        builder: (context, _) => _workoutLead(routine),
      ),
      if (glassEdition) ...[
        const SizedBox(height: 12),
        for (final (icon, title, subtitle, open) in [
          (
            Icons.calendar_view_week_outlined,
            'Routines',
            'Plan strength and cardio',
            () => _selectDestination(_destinations.indexOf(_HubTab.train)),
          ),
          (
            Icons.insights_outlined,
            'Training insights',
            'Review trends and personal bests',
            () => _selectDestination(_destinations.indexOf(_HubTab.progress)),
          ),
          (
            Icons.auto_awesome_outlined,
            'Workout assistant',
            'Ask a question or build a routine',
            openHistoryAi,
          ),
        ]) ...[
          GlassSurface(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: context.colors.primaryContainer,
                foregroundColor: context.colors.onPrimaryContainer,
                child: Icon(icon),
              ),
              title: Text(title),
              subtitle: Text(subtitle),
              trailing: const Icon(Icons.arrow_forward_rounded),
              onTap: open,
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
      const Section('This week'),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${stats.week.length} / ${s.data['goal']} sessions this week',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            if (!glassEdition) const SizedBox(height: 16),
            if (!glassEdition)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: List.generate(7, (i) {
                  final day = weekStart(today).add(Duration(days: i));
                  final trained = stats.week.any(
                    (w) =>
                        dateKey(
                          DateTime.fromMillisecondsSinceEpoch(
                            integer(w['date']),
                          ),
                        ) ==
                        dateKey(day),
                  );
                  return Column(
                    children: [
                      Text(['M', 'T', 'W', 'T', 'F', 'S', 'S'][i]),
                      const SizedBox(height: 8),
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: trained
                            ? context.trainingAccent
                            : day.day == today.day
                            ? context.insightAccent
                            : Theme.of(context).scaffoldBackgroundColor,
                        child: trained
                            ? Icon(
                                Icons.check,
                                size: 18,
                                color: Theme.of(context)
                                    .scaffoldBackgroundColor,
                              )
                            : Text(
                                '${day.day}',
                                style: TextStyle(
                                  color: day.day == today.day
                                      ? Theme.of(context)
                                            .scaffoldBackgroundColor
                                      : context.colors.onSurface,
                                ),
                              ),
                      ),
                    ],
                  );
                }),
              ),
          ],
        ),
      ),
      Row(
        children: [
          metric(
            'Completed sets this week',
            '${stats.weeklySets}',
            context.trainingAccent,
          ),
          const SizedBox(width: 12),
          metric(
            'Volume this week',
            s.weight(stats.weeklyVolume),
            context.insightAccent,
          ),
        ],
      ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Level ${stats.level} · ${stats.rank}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: stats.xp % 500 / 500,
              color: context.trainingAccent,
            ),
            const SizedBox(height: 10),
            Text('${stats.xp % 500} / 500 XP · ${stats.streak} active weeks'),
          ],
        ),
      ),
      Section(
        'Recent sessions',
        action: TextButton(
          onPressed: () => openWorkoutSearch(journal: true),
          child: const Text('See all'),
        ),
      ),
      ...history(s.workouts.take(3).toList()),
      const Section('Weekly coach'),
      Panel(
        child: AiAction(
          title: 'Review this week',
          answer: (_) => workoutAdviceOnline(
            context,
            'weekly',
            weeklyAiData(s, DateTime.now()),
          ),
          result: (value) => weeklyCoachResult(context, s, value),
        ),
      ),
      const Section('Daily check-in'),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hydration',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            Text('$water glasses · ${water * 250} ml today'),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: (water / 8).clamp(0, 1),
              color: context.insightAccent,
            ),
            Row(
              children: [
                IconButton(
                  tooltip: 'Remove a glass',
                  onPressed: water == 0
                      ? null
                      : () {
                          (s.data['water'] as Map)[dateKey(today)] = water - 1;
                          s.save();
                        },
                  icon: const Icon(Icons.remove),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    (s.data['water'] as Map)[dateKey(today)] = water + 1;
                    s.save();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Log 250 ml'),
                ),
              ],
            ),
            Text(
              'A tracking aid; your fluid needs may vary.',
              style: TextStyle(fontSize: 12, color: context.subtle),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _glassWeek(DateTime today, TrainingStats stats) {
    final monday = weekStart(today);
    final trainedDays = {
      for (final workout in stats.week)
        dateKey(DateTime.fromMillisecondsSinceEpoch(integer(workout['date']))),
    };
    final dates = MaterialLocalizations.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final cellWidth = box.maxWidth / 7;
        final minimum = MediaQuery.textScalerOf(context).scale(14) * 3;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < 7; i++)
                _glassDay(
                  DateTime(monday.year, monday.month, monday.day + i),
                  today,
                  trainedDays,
                  dates,
                  i,
                  cellWidth < minimum ? minimum : cellWidth,
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _glassDay(
    DateTime day,
    DateTime today,
    Set<String> trainedDays,
    MaterialLocalizations dates,
    int index,
    double width,
  ) {
    final selected = DateUtils.isSameDay(day, today);
    final trained = trainedDays.contains(dateKey(day));
    final foreground = selected
        ? context.colors.onPrimary
        : context.colors.onSurface;
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected ? context.colors.primary : context.colors.surface,
          borderRadius: BorderRadius.circular(12),
          child: Tooltip(
            message: dates.formatFullDate(day),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: day.isAfter(today)
                  ? null
                  : () => calendar(initialDay: day),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    Text(
                      const ['M', 'T', 'W', 'T', 'F', 'S', 'S'][index],
                      style: TextStyle(fontSize: 11, color: foreground),
                    ),
                    Text(
                      '${day.day}',
                      style: TextStyle(
                        color: foreground,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Icon(
                      trained ? Icons.circle : Icons.circle_outlined,
                      size: 5,
                      color: trained
                          ? foreground
                          : foreground.withValues(alpha: .45),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Json> prepare(List<Json> entries) => entries.map((e) {
    final planned = s.entry(
      e,
      sets: rows(e['sets']).length,
      reps: rows(e['sets']).isEmpty
          ? 8
          : integer(rows(e['sets']).first['reps']),
    );
    final original = rows(e['sets']);
    for (var i = 0; i < original.length; i++) {
      (planned['sets'] as List)[i]['reps'] = original[i]['reps'];
    }
    planned.addAll({
      for (final key in [
        'mode',
        'superset',
        'restSeconds',
        'repMin',
        'repMax',
        'increment',
      ])
        if (e.containsKey(key)) key: e[key],
    });
    for (var i = 0; i < original.length; i++) {
      for (final key in ['seconds', 'distance', 'assistance', 'type']) {
        if (original[i].containsKey(key)) {
          (planned['sets'] as List)[i][key] = original[i][key];
        }
      }
    }
    return planned;
  }).toList();
  List<Widget> train() => [
    const PageHeading(
      'Train with intent.',
      'Start a session or plan your training week.',
    ),
    FilledButton.icon(
      onPressed: () => launch('Freestyle session', []),
      icon: const Icon(Icons.add),
      label: const Text('Start freestyle workout'),
    ),
    const Section('Quick starts'),
    Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final name in workoutPresetNames)
          ActionChip(
            label: Text(name),
            onPressed: () {
              final entries = presetEntries(s, name);
              if (entries.isEmpty) {
                message(context, 'No exercises are available for this preset.');
                return;
              }
              launch('$name session', entries);
            },
          ),
      ],
    ),
    if (communityEnabled) ...[
      gymTile(),
      ListenableBuilder(
        listenable: cloud,
        builder: (context, _) =>
            switch (cloud.verified && !cloud.recoveryRequired
            ? cloud.user?.id
            : null) {
              final String subject => GymRoutineTile(
                key: ValueKey(subject),
                action: cloud.communityAction,
                subject: subject,
                store: s,
                online: cloud.online,
                startWorkout: (name, entries) =>
                    launch(name, s.prepare(entries)),
              ),
              null => const SizedBox.shrink(),
            },
      ),
    ],
    Section(
      'Your weekly split',
      action: IconButton(
        tooltip: 'Plate calculator',
        onPressed: () => plates(context, s),
        icon: const Icon(Icons.calculate_outlined),
      ),
    ),
    ...List.generate(7, (i) {
      final r = s.routine(i + 1);
      return Panel(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${days[i]} · ${r?['name'] ?? 'Not planned'}'),
          subtitle: Text(
            r?['rest'] == true
                ? 'Rest day'
                : '${rows(r?['entries']).length} exercises',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RoutineEditor(store: s, day: i + 1),
            ),
          ),
        ),
      );
    }),
    const Section('Exercise library'),
    OutlinedButton.icon(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TemplatesScreen(
            store: s,
            shareAction: communityEnabled && cloud.verified
                ? cloud.communityAction
                : null,
          ),
        ),
      ),
      icon: const Icon(Icons.bookmarks_outlined),
      label: const Text('Reusable workout templates'),
    ),
    OutlinedButton.icon(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => LibraryScreen(store: s)),
      ),
      icon: const Icon(Icons.search),
      label: Text('Browse ${s.catalog.length} exercises'),
    ),
  ];
  Future<void> pickProgressExercise() async {
    final exercise = await Navigator.push<Json>(
      context,
      MaterialPageRoute(builder: (_) => LibraryScreen(store: s, picking: true)),
    );
    if (exercise != null && mounted) {
      await exerciseHistory(integer(exercise['id']));
    }
  }

  List<Widget> history(List<Json> workouts) => workouts.isEmpty
      ? [
          const Panel(
            child: Text(
              'Day one starts here. Your completed workouts will appear here.',
            ),
          ),
        ]
      : workouts
            .map(
              (w) => Panel(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: context.colors.primaryContainer,
                    foregroundColor: context.colors.onPrimaryContainer,
                    child: Icon(
                      w['cardio'] is Map
                          ? cardioIcon('${w['cardio']['activity']}')
                          : Icons.fitness_center,
                      size: 19,
                    ),
                  ),
                  title: Text('${w['name']}'),
                  subtitle: Text(
                    w['cardio'] != null
                        ? '${dateLabel(integer(w['date']))}\n${(number(w['cardio']['distanceMeters']) / 1000).toStringAsFixed(2)} km · ${integer(w['duration']) ~/ 60} min · GPS'
                        : '${dateLabel(integer(w['date']))}\n${setCount(w)} sets · ${integer(w['duration']) ~/ 60} min · ${s.weight(volume(w))} volume',
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => details(w),
                ),
              ),
            )
            .toList();
  Future<void> details(Json w) async {
    if (w['cardio'] != null) {
      await showCardioDetails(context, s, w);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * .85,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            PageHeading(
              '${w['name']}',
              '${dateLabel(integer(w['date']))} · ${integer(w['duration']) ~/ 60} min · ${number(w['calories']).round()} estimated kcal',
            ),
            if ('${w['notes'] ?? ''}'.isNotEmpty) Text('${w['notes']}'),
            ...rows(w['entries']).map(
              (e) => Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${e['name']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    ...rows(e['sets']).map(
                      (r) => Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          '${r['type']} · ${setDescription(e, r, s.weight)}${number(r['rpe']) > 0 ? ' · RPE ${r['rpe']}' : ''}',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                launch(
                  '${w['name']}',
                  rows(w['entries'])
                      .map(
                        (e) => {
                          ...copyJson(e),
                          'sets': rows(e['sets'])
                              .map(
                                (r) => {
                                  ...r,
                                  'complete': false,
                                  'holdStartedAt': 0,
                                  'holdElapsedMillis': 0,
                                },
                              )
                              .toList(),
                        },
                      )
                      .toList(),
                );
              },
              child: const Text('Repeat session'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => WorkoutScreen(store: s, editing: w),
                  ),
                );
              },
              child: const Text('Edit saved workout'),
            ),
            OutlinedButton(
              onPressed: () => SharePlus.instance.share(
                ShareParams(
                  text: shareText(w),
                  sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
                ),
              ),
              child: const Text('Share session'),
            ),
            TextButton(
              onPressed: () async {
                if (!await confirm(
                  c,
                  'Delete session?',
                  'Its sets and workout XP will be removed.',
                  action: 'Delete',
                )) {
                  return;
                }
                await s.deleteWorkout(w);
                if (!c.mounted || !mounted) return;
                Navigator.pop(c);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text('Session deleted'),
                    action: SnackBarAction(
                      label: 'Undo',
                      onPressed: () {
                        s.undoDelete(w);
                      },
                    ),
                  ),
                );
              },
              child: Text(
                'Delete session',
                style: TextStyle(color: context.cautionAccent),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String shareText(Json w) =>
      'MyRoutine · ${w['name']}\n${dateLabel(integer(w['date']))}\n${setCount(w)} sets · ${s.weight(volume(w))} volume\n${rows(w['entries']).map((e) => '${e['name']}: ${rows(e['sets']).map((r) => setDescription(e, r, s.weight)).join(', ')}').join('\n')}';
  Future<void> exerciseHistory(int id) async {
    final e = s.catalog.firstWhere(
      (e) => integer(e['id']) == id,
      orElse: () => s.exercise(id),
    );
    final matches = s.workouts
        .where((w) => rows(w['entries']).any((e) => integer(e['id']) == id))
        .toList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * .8,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            PageHeading(
              '${e['name']}',
              'Your recorded performance across sessions',
            ),
            TrendChart(workouts: matches, store: s, exerciseId: id),
            ...matches.map((w) {
              final entry = rows(w['entries'])
                  .firstWhere((e) => integer(e['id']) == id);
              final sets = rows(entry['sets']);
              final best = sets.fold<double>(
                0,
                (v, r) => e1rm(number(r['weight']), integer(r['reps'])) > v
                    ? e1rm(number(r['weight']), integer(r['reps']))
                    : v,
              );
              return Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dateLabel(integer(w['date']))),
                    if (loggingMode(entry) == 'Strength')
                      Text(
                        '${s.weight(best)} estimated 1RM',
                        style: TextStyle(color: context.trainingAccent),
                      ),
                    ...sets.map(
                      (r) => Text(setDescription(entry, r, s.weight)),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Future<void> calendar({DateTime? initialDay}) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initialDay ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (date == null || !mounted) return;
    final matches = s.workouts
        .where(
          (w) =>
              dateKey(
                DateTime.fromMillisecondsSinceEpoch(integer(w['date'])),
              ) ==
              dateKey(date),
        )
        .toList();
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (c) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          PageHeading(
            dateLabel(date.millisecondsSinceEpoch),
            '${matches.length} sessions',
          ),
          ...history(matches),
        ],
      ),
    );
  }

  List<Widget> quests() {
    final stats = s.stats;
    final definitions = [
      (
        'showup',
        'Show up for yourself',
        stats.week.length,
        integer(s.data['goal']),
        150,
      ),
      ('sets', 'Rep by rep', stats.weeklySets, 40, 100),
      ('volume', 'Move a mountain', stats.weeklyVolume.toInt(), 10000, 100),
    ];
    return [
      PageHeading(stats.rank, 'Level ${stats.level} · ${stats.xp} lifetime XP'),
      LinearProgressIndicator(
        value: stats.xp % 500 / 500,
        color: context.trainingAccent,
      ),
      Text('${stats.xpToNextLevel} XP to Level ${stats.level + 1}'),
      if (stats.nextRank case (final level, final title))
        Text('Next title: $title at Level $level'),
      const Section('Weekly quests'),
      const Text('Reset each Monday. Rest days are part of the game.'),
      ...definitions.map((q) {
        final id =
                'claim_${weekStart(DateTime.now()).millisecondsSinceEpoch}_${q.$1}',
            claimed = (s.data['claims'] as List).contains(id);
        return Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                q.$2,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text('${q.$3} / ${q.$4} · +${q.$5} XP'),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: (q.$3 / q.$4).clamp(0, 1),
                color: context.insightAccent,
              ),
              if (claimed)
                Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'Reward collected ✓',
                    style: TextStyle(color: context.trainingAccent),
                  ),
                ),
              if (!claimed && q.$3 >= q.$4)
                TextButton(
                  onPressed: () {
                    (s.data['claims'] as List).add(id);
                    s.data['questXp'] = integer(s.data['questXp']) + q.$5;
                    s.save();
                  },
                  child: const Text('Claim reward'),
                ),
            ],
          ),
        );
      }),
      const Section('Trophy cabinet'),
      ...trophies(stats).map((t) {
        final unlocked = (s.data['unlocks'] as Map)[t.id];
        return Panel(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              unlocked == null ? Icons.lock_outline : Icons.emoji_events,
              color: unlocked == null ? context.subtle : context.cautionAccent,
            ),
            title: Text(t.name),
            subtitle: Text(
              unlocked == null
                  ? '${t.description} · ${t.progress is int ? t.progress : t.progress.toStringAsFixed(1)} / ${t.target}'
                  : 'Earned ${dateLabel(integer(unlocked))}',
            ),
          ),
        );
      }),
    ];
  }

  List<Widget> athlete() => [
    PageHeading(
      '${s.profile?['name']}',
      'Profile, account, and training preferences.',
    ),
    Panel(
      child: ListTile(
        leading: const Icon(Icons.cloud_outlined),
        title: const Text('Account and cloud sync'),
        subtitle: const Text('Manage sign-in and cloud sync'),
        onTap: openCloudAccount,
      ),
    ),
    const Section('Preferences'),
    Panel(
      child: ListTile(
        leading: const Icon(Icons.explore_outlined),
        title: const Text('Replay app tour'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _goToTourStep(0),
      ),
    ),
    AppearanceOptions(
      mode: routineThemeMode(s.data['appearance']),
      onChanged: (mode) => s.update('appearance', mode.name),
    ),
    Panel(
      child: ListTile(
        leading: const Icon(Icons.notifications_outlined),
        title: const Text('Training reminders'),
        subtitle: const Text('Choose days and times for your workouts'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ReminderScreen(store: s)),
        ),
      ),
    ),
    if (widget.communityPush case final push? when push.supported)
      ListenableBuilder(
        listenable: push,
        builder: (context, _) => Panel(
          child: SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('Community phone alerts'),
            subtitle: Text(
              push.problem ??
                  (!cloud.verified
                      ? 'Sign in with a verified account to enable alerts'
                      : !push.available
                      ? 'Phone alerts are unavailable on this installation'
                      : push.enabled && !push.registered
                      ? 'Connecting this phone to Community'
                      : 'Direct routine shares, follow requests, and post updates'),
            ),
            value: push.enabled,
            onChanged: push.canChange && !push.busy ? push.change : null,
          ),
        ),
      ),
    Panel(
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Physical profile'),
            subtitle: Text(
              '${s.weight(number(s.profile?['weightKg']))} · ${s.profile?['heightCm']} cm',
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => editProfile(context, s),
          ),
          DropdownButtonFormField<int>(
            initialValue: integer(s.data['goal']),
            decoration: const InputDecoration(labelText: 'Weekly session goal'),
            items: List.generate(
              5,
              (i) => DropdownMenuItem(
                value: i + 2,
                child: Text('${i + 2} sessions'),
              ),
            ),
            onChanged: (v) => s.update('goal', v),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'kg', label: Text('Kilograms')),
              ButtonSegment(value: 'lb', label: Text('Pounds')),
            ],
            selected: {s.unit},
            onSelectionChanged: (v) => s.update('unit', v.first),
          ),
          if (Platform.isAndroid)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('Allow precise rest alerts'),
              subtitle: const Text(
                'Android can delay background timers without this access.',
              ),
              onTap: () async {
                try {
                  await RoutineStore.channel.invokeMethod('requestPreciseRest');
                } catch (error) {
                  if (mounted) {
                    message(
                      context,
                      'Could not open rest-alert settings: $error',
                    );
                  }
                }
              },
            ),
        ],
      ),
    ),
    Section(
      'Bodyweight journal',
      action: IconButton(
        tooltip: 'Log bodyweight',
        onPressed: logWeight,
        icon: const Icon(Icons.add),
      ),
    ),
    TrendChart(workouts: s.workouts, store: s, metric: 'bodyweight'),
    ...rows(s.data['bodyweights']).reversed.map(
      (w) => Panel(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.weight(number(w['kg']))),
          subtitle: Text('${w['label'] ?? dateLabel(integer(w['date']))}'),
          trailing: IconButton(
            tooltip: 'Delete check-in',
            onPressed: () async {
              if (await confirm(
                context,
                'Delete check-in?',
                'Remove this bodyweight entry?',
                action: 'Delete',
              )) {
                (s.data['bodyweights'] as List).removeWhere(
                  (e) => e['date'] == w['date'] && e['kg'] == w['kg'],
                );
                await s.save();
              }
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      ),
    ),
    const Section('Your data'),
    Panel(
      child: Column(
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.file_download_outlined),
            title: const Text('Export workout CSV'),
            onTap: () => exportFile('MyRoutine-workouts.csv', s.csv()),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.backup_outlined),
            title: const Text('Save complete backup'),
            subtitle: const Text(
              'Workouts, routines, profile, rewards and draft',
            ),
            onTap: () => exportFile('MyRoutine-backup.json', s.backup()),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.restore),
            title: const Text('Restore backup'),
            onTap: restore,
          ),
        ],
      ),
    ),
    Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        'Stored on this device. Calorie and 1RM values are estimates. Back up before changing devices.',
        style: TextStyle(color: context.subtle),
      ),
    ),
  ];
  Future<void> exportFile(String name, String contents) async {
    try {
      final result = await FilePicker.saveFile(
        dialogTitle: 'Save $name',
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode(contents)),
      );
      if (result != null && mounted) message(context, 'Saved $name');
    } catch (e) {
      if (mounted) message(context, 'Could not export: $e');
    }
  }

  Future<void> restore() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null || !mounted) return;
      if (!await confirm(
        context,
        'Replace data with backup?',
        'Your current Flutter data will be replaced. Save a backup first.',
        action: 'Restore',
      )) {
        return;
      }
      await s.restore(utf8.decode(await file.readAsBytes()));
      if (mounted) message(context, 'Backup restored');
    } catch (e) {
      if (mounted) message(context, 'Could not restore: $e');
    }
  }

  Future<void> logWeight() async {
    final controller = TextEditingController();
    var sync = true;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Bodyweight check-in'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: 'Weight (${s.unit})'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use for profile weight'),
                value: sync,
                onChanged: (v) => set(() => sync = v!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final value = double.tryParse(controller.text),
                    kg = s.storedWeight(value ?? 0);
                if (value == null || !kg.isFinite || kg <= 0 || kg > 500) {
                  message(c, 'Enter a valid bodyweight');
                  return;
                }
                (s.data['bodyweights'] as List).add({
                  'date': DateTime.now().millisecondsSinceEpoch,
                  'kg': kg,
                });
                if (sync) (s.data['profile'] as Map)['weightKg'] = kg;
                await s.save();
                if (c.mounted) Navigator.pop(c);
              },
              child: const Text('Log weight'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
  }
}
