import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud_service.dart';
import 'models.dart';
import 'ranked_search.dart';
import 'workout_ai.dart';

class WorkoutAiScope extends InheritedWidget {
  const WorkoutAiScope({super.key, required this.cloud, required super.child});

  final CloudService cloud;

  static CloudService? maybeCloud(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkoutAiScope>()?.cloud;

  @override
  bool updateShouldNotify(WorkoutAiScope oldWidget) => oldWidget.cloud != cloud;
}

typedef OnlineAiReply = ({Json? value, String? note});

Future<OnlineAiReply> requestWorkoutAi(
  BuildContext context,
  String operation,
  Json input,
) async {
  final cloud = WorkoutAiScope.maybeCloud(context);
  final subject = cloud?.user?.id;
  if (cloud == null ||
      subject == null ||
      !cloud.verified ||
      !cloud.online ||
      cloud.deleting ||
      cloud.recoveryRequired) {
    return (value: null, note: null);
  }
  const fallback =
      'Online AI is unavailable. Showing the built-in assistant’s result.';
  try {
    final response = await Supabase.instance.client.functions
        .invoke(
          'workout-ai',
          region: switch (operation) {
            'cardio' || 'routine' || 'createRoutine' || 'set' => 'us-west-2',
            _ => 'us-east-1',
          },
          body: {'operation': operation, 'data': input},
        )
        .timeout(const Duration(seconds: 85));
    if (cloud.user?.id != subject) {
      throw const FormatException('The signed-in account changed. Ask again.');
    }
    final value = response.data;
    return value is Json
        ? (value: value, note: null)
        : (value: null, note: fallback);
  } on FunctionException catch (error) {
    return (
      value: null,
      note: error.status == 429
          ? 'Online AI is at its request limit. Showing the built-in assistant’s result.'
          : fallback,
    );
  } on FormatException {
    rethrow;
  } catch (_) {
    return (value: null, note: fallback);
  }
}

Future<Json> workoutAdviceOnline(
  BuildContext context,
  String operation,
  Json input,
) async {
  final local = workoutAdvice(operation, input);
  final text = input['text'];
  List<Json> choices() {
    final catalog = rows(input['choices']);
    if (catalog.length <= 100) return catalog;
    final ranked = text is String
        ? (catalog
              .map(
                (entry) => (
                  entry: entry,
                  score: entry['id'] == local['exerciseId']
                      ? 100000
                      : RankedSearch(entry['name'] as String).score(text),
                ),
              )
              .where((candidate) => candidate.score > 0)
              .toList()
            ..sort((a, b) => b.score.compareTo(a.score)))
        : const <({Json entry, int score})>[];
    final selected = <Object?, Json>{
      for (final choice in [...ranked.map((match) => match.entry), ...catalog])
        choice['id']: choice,
    };
    return selected.values.take(100).toList();
  }

  final payload = switch (operation) {
    'history' || 'set' => {...input, 'choices': choices()},
    'weekly' => {
      'current': input['current'],
      'previous': input['previous'],
      if (input['missed'] case final Json missed)
        'missed': {
          'name': (missed['name'] as String).characters.take(100).toString(),
          'fromDay': missed['fromDay'],
          'toDay': missed['toDay'],
        },
      'computed': _computed(local),
      if (text is String && text.isNotEmpty) 'text': text,
    },
    'cardio' => {
      ...input,
      'splits': rows(input['splits']).take(50).toList(),
      'computed': _computed(local),
    },
    'routine' => {
      'minutes': input['minutes'],
      'equipment': input['equipment'],
      'current': rows(input['entries'])
          .take(75)
          .map((entry) => entry['id'])
          .toList(),
      'sources': rows(input['entries']).take(75).toList(),
      'choices': choices(),
      if (text is String && text.isNotEmpty) 'text': text,
    },
    _ => throw const FormatException('Unknown workout tool.'),
  };
  final reply = await requestWorkoutAi(context, operation, payload);
  final remote = reply.value;
  if (remote == null) return {...local, 'aiNote': ?reply.note};
  if (remote['clarify'] is String) {
    // The built-in parser can still answer requests it recognizes confidently.
    return local['clarify'] == null ? local : {'clarify': remote['clarify']};
  }
  return switch (operation) {
    'weekly' || 'cardio' => {
      ...local,
      if (remote['finding'] case final String finding) 'aiFinding': finding,
      if (remote['suggestion'] case final String suggestion)
        'aiSuggestion': suggestion,
    },
    'routine' => workoutAdvice('routine', {
      ...input,
      'proposal': remote['items'],
    }),
    'history' || 'set' => remote,
    _ => local,
  };
}

Json _computed(Json local) => {
  for (final key in ['finding', 'timing', 'splitsNote', 'suggestion'])
    if (local[key] case final String text)
      key: text.characters.take(800).toString(),
};
