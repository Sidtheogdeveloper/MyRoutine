import 'package:flutter/material.dart';

import 'theme.dart';

enum TourArea {
  home,
  strength,
  cardio,
  progress,
  quests,
  social,
  gym,
  challenges,
  you,
}

enum FeatureTourStep {
  home(
    TourArea.home,
    Icons.home_outlined,
    'Start on Home',
    'Start today’s workout or resume an unfinished session. See all opens your workout journal, and Daily check-in lets you log water.',
  ),
  routines(
    TourArea.strength,
    Icons.fitness_center,
    'Build your training plan',
    'In Train → Strength, choose a day to plan your routine or start a freestyle workout. Browse the Exercise library to find or add an exercise. Save workouts you repeat as reusable templates.',
  ),
  logging(
    TourArea.strength,
    Icons.checklist_rounded,
    'Log sets and use timers',
    'In a workout, enter the weight and reps, then tap the checkmark to complete a set. Use the hold timer for planks and the rest timer between sets. Drag to reorder exercises and tap Finish to save.',
  ),
  cardio(
    TourArea.cardio,
    Icons.directions_run,
    'Track outdoor cardio',
    'Choose an activity such as running, walking, or cycling. Set a goal or audio cues, then start GPS tracking when you’re ready. Finish & save to review your route, splits, and moving time.',
  ),
  progress(
    TourArea.progress,
    Icons.insights,
    'Read your progress',
    'See this week’s training at a glance. Open Records, Breakdown, or Journal for details. Switch the Trends chart between volume, consistency, and bodyweight, then tap the graph to inspect a date.',
  ),
  quests(
    TourArea.quests,
    Icons.emoji_events_outlined,
    'Earn XP and achievements',
    'Complete workouts to earn XP and level up. Open Quests to check weekly goals, claim earned rewards, and see your trophy cabinet.',
  ),
  social(
    TourArea.social,
    Icons.groups_outlined,
    'Find and follow people',
    'Sign in and create a Community profile to join. Search for people or gyms, use + to post a milestone, photo, or template, and open the inbox for shared routines or follow requests.',
  ),
  gym(
    TourArea.gym,
    Icons.sports_outlined,
    'Train with your gym',
    'Open Community → My Gym to join your gym or set one up as an owner. Assigned trainers can review eligible synced workouts and update your training plan.',
  ),
  challenges(
    TourArea.challenges,
    Icons.flag_outlined,
    'Join a challenge',
    'Open Community → Challenges to find or create a challenge with friends or your gym. Check its rules to see which sessions count toward the goal.',
  ),
  coach(
    TourArea.home,
    Icons.auto_awesome_outlined,
    'Ask the workout assistant',
    'Tap the sparkle icon to ask about workout history or adapt a planned workout. Review the suggested changes before starting, or use Weekly coach on Home to recap your week.',
  ),
  account(
    TourArea.you,
    Icons.manage_accounts_outlined,
    'Set up your account and preferences',
    'In You, sign in for cloud sync, set training reminders, and choose your units or theme. Log bodyweight or use Your data to export and restore a backup.',
  );

  const FeatureTourStep(this.area, this.icon, this.title, this.instructions);

  final TourArea area;
  final IconData icon;
  final String title, instructions;

  bool get requiresCommunity => switch (area) {
    TourArea.social || TourArea.gym || TourArea.challenges => true,
    _ => false,
  };
}

class FeatureTourPanel extends StatelessWidget {
  const FeatureTourPanel({
    super.key,
    required this.step,
    required this.index,
    required this.total,
    required this.onBack,
    required this.onNext,
    required this.onSkip,
  });

  final FeatureTourStep step;
  final int index, total;
  final VoidCallback? onBack, onNext, onSkip;

  @override
  Widget build(BuildContext context) => Material(
    elevation: 8,
    color: context.colors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      side: BorderSide(color: context.colors.outlineVariant),
    ),
    clipBehavior: Clip.antiAlias,
    child: ListView(
      key: ValueKey(step),
      primary: false,
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'App tour · ${index + 1} of $total',
                style: TextStyle(
                  color: context.subtle,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(onPressed: onSkip, child: const Text('Skip tour')),
          ],
        ),
        LinearProgressIndicator(
          value: (index + 1) / total,
          borderRadius: BorderRadius.circular(8),
          minHeight: 4,
        ),
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          header: true,
          child: Row(
            children: [
              Icon(step.icon, color: context.trainingAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  step.title,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          step.instructions,
          style: TextStyle(color: context.subtle, height: 1.35),
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            if (index > 0)
              TextButton(onPressed: onBack, child: const Text('Back')),
            const Spacer(),
            FilledButton(
              onPressed: onNext,
              child: Text(index + 1 == total ? 'Finish tour' : 'Next'),
            ),
          ],
        ),
      ],
    ),
  );
}
