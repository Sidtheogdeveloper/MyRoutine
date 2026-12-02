import 'package:flutter/material.dart';

import 'cloud_account.dart';
import 'cloud_service.dart';
import 'theme.dart';

import 'onboarding_style.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.cloud,
    required this.onProfile,
  });
  final CloudService cloud;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) => Center(
          child: SizedBox(
            width: 520,
            child: ListView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 14,
              ),
              children: [
                Stack(
                  children: [
                    TrainingHero(
                      height: (constraints.maxHeight * .46).clamp(220, 410),
                      showBrand: glassEdition,
                    ),
                    if (!glassEdition)
                      const Positioned(
                        top: 14,
                        left: 24,
                        right: 24,
                        child: RoutineWordmark(overPhoto: true),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: ListenableBuilder(
                    listenable: cloud,
                    builder: (context, _) {
                      final signedIn = cloud.user != null;
                      void account(AccountPage page) {
                        Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CloudAccountScreen(
                              cloud: cloud,
                              initialPage: page,
                              returnWhenVerified: true,
                            ),
                          ),
                        );
                      }

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: signedIn
                                      ? 'You’re in.\n'
                                      : glassEdition
                                      ? 'My'
                                      : 'Make every\n',
                                ),
                                TextSpan(
                                  text: signedIn
                                      ? 'Let’s get moving.'
                                      : glassEdition
                                      ? 'Routine'
                                      : 'rep count.',
                                  style: TextStyle(
                                    color: context.trainingAccent,
                                  ),
                                ),
                              ],
                            ),
                            textAlign: glassEdition ? TextAlign.center : null,
                            style: TextStyle(
                              fontSize: constraints.maxWidth < 360 ? 44 : 54,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -2.8,
                              height: .98,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            cloud.restoring
                                ? 'Checking for workouts and routines saved to your account.'
                                : signedIn
                                ? 'Set up your athlete profile to start logging workouts.'
                                : 'Build your routine, log your lifts and track every kilometre.',
                            textAlign: glassEdition ? TextAlign.center : null,
                            style: TextStyle(
                              color: context.subtle,
                              fontSize: 16,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 22),
                          if (cloud.restoring) ...[
                            const LinearProgressIndicator(),
                            const SizedBox(height: 14),
                          ],
                          _WelcomePrimary(
                            onPressed: cloud.restoring
                                ? null
                                : signedIn
                                ? onProfile
                                : () => account(AccountPage.signUp),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    signedIn
                                        ? 'Create your athlete profile'
                                        : 'Create an account',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                                const Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                          if (!signedIn) ...[
                            const SizedBox(height: 9),
                            OutlinedButton(
                              onPressed: () => account(AccountPage.signIn),
                              style: onboardingOutline(context),
                              child: const Text('Sign in'),
                            ),
                            TextButton.icon(
                              onPressed: onProfile,
                              icon: const Icon(
                                Icons.phone_android_outlined,
                                size: 16,
                              ),
                              label: const Text('Continue offline'),
                            ),
                          ] else if (!cloud.verified)
                            TextButton(
                              onPressed: () => account(AccountPage.signIn),
                              child: const Text('Verify my email'),
                            ),
                          if (signedIn &&
                              !cloud.restoring &&
                              cloud.problem != null)
                            TextButton(
                              onPressed: cloud.refresh,
                              child: const Text('Retry cloud restore'),
                            ),
                          if (cloud.store.migrationWarning case final warning?)
                            Text(warning),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _WelcomePrimary extends StatelessWidget {
  const _WelcomePrimary({required this.onPressed, required this.child});

  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final button = FilledButton(
      onPressed: onPressed,
      style: onboardingPrimary,
      child: child,
    );
    if (!glassEdition || onPressed == null) return button;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: context.trainingAccent.withValues(alpha: .22),
            blurRadius: 20,
            spreadRadius: -7,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: button,
    );
  }
}
