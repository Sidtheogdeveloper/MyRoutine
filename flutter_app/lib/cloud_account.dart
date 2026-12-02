import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dart:async';

import 'cloud_service.dart';
import 'models.dart';
import 'onboarding_style.dart';
import 'theme.dart';

enum AccountPage { signIn, signUp, reset }

class CloudAccountScreen extends StatefulWidget {
  const CloudAccountScreen({
    super.key,
    required this.cloud,
    this.initialPage = AccountPage.signIn,
    this.returnWhenVerified = false,
  });
  final CloudService cloud;
  final AccountPage initialPage;
  final bool returnWhenVerified;
  @override
  State<CloudAccountScreen> createState() => _CloudAccountScreenState();
}

class _CloudAccountScreenState extends State<CloudAccountScreen> {
  final form = GlobalKey<FormState>();
  final email = TextEditingController();
  final confirmPassword = TextEditingController();
  late AccountPage page = widget.initialPage;
  bool accountWasVerified = false;

  @override
  void initState() {
    super.initState();
    accountWasVerified = cloud.verified;
    cloud.addListener(onAccountChanged);
  }

  void onAccountChanged() {
    if (!widget.returnWhenVerified ||
        accountWasVerified ||
        !cloud.verified ||
        cloud.recoveryRequired) {
      return;
    }
    accountWasVerified = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    });
  }

  bool showPassword = false;
  DateTime? resendAfter;
  Timer? resendTimer;

  void switchPage(AccountPage value) => setState(() {
    page = value;
    showPassword = false;
    message = null;
    password.clear();
    confirmPassword.clear();
  });

  Future<void> sendVerification(String address) async {
    await cloud.auth!.resend(
      type: OtpType.signup,
      email: address,
      emailRedirectTo: CloudService.callback,
    );
    if (!mounted) return;
    setState(
      () => resendAfter = DateTime.now().add(const Duration(seconds: 60)),
    );
    resendTimer?.cancel();
    resendTimer = Timer(const Duration(seconds: 60), () {
      if (mounted) setState(() => resendAfter = null);
    });
  }

  List<Widget> signedOut(GoTrueClient auth, bool enabled) {
    final signUp = page == AccountPage.signUp;
    final reset = page == AccountPage.reset;
    return [
      Text(
        switch (page) {
          AccountPage.signIn => 'Welcome back.',
          AccountPage.signUp => 'Create your account.',
          AccountPage.reset => 'Reset your password.',
        },
        style: const TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w900,
          letterSpacing: -1.2,
          height: 1.05,
        ),
      ),
      const SizedBox(height: 8),
      Text(
        reset
            ? 'Enter your email to get a reset link.'
            : signUp
            ? 'Use the email from your previous MyRoutine account to restore saved workouts.'
            : cloud.googleConfigured
            ? 'Sign in with Google or your email.'
            : 'Sign in with your email.',
        style: TextStyle(color: context.subtle, fontSize: 15),
      ),
      const SizedBox(height: 18),
      if (!reset) ...[
        SegmentedButton<AccountPage>(
          showSelectedIcon: false,
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(0, 46)),
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? context.colors.secondaryContainer
                  : context.colors.surface,
            ),
          ),
          segments: const [
            ButtonSegment(value: AccountPage.signIn, label: Text('Sign in')),
            ButtonSegment(value: AccountPage.signUp, label: Text('Sign up')),
          ],
          selected: {page},
          onSelectionChanged: busy
              ? null
              : (selected) => switchPage(selected.single),
        ),
        const SizedBox(height: 14),
      ],
      if (!reset && cloud.googleConfigured) ...[
        OutlinedButton.icon(
          style: onboardingOutline(context),
          onPressed: enabled ? () => run(cloud.signInWithGoogle) : null,
          icon: const Icon(Icons.account_circle_outlined),
          label: const Text('Continue with Google'),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'or use email',
                style: TextStyle(color: context.subtle),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: 12),
      ],
      AutofillGroup(
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: email,
                enabled: !busy,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(
                  labelText: 'Email address',
                  prefixIcon: Icon(Icons.mail_outline),
                ),
                textInputAction: reset
                    ? TextInputAction.done
                    : TextInputAction.next,
                validator: (v) =>
                    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                        .hasMatch(v?.trim() ?? '')
                    ? null
                    : 'Enter a valid email address.',
              ),
              if (!reset) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: password,
                  enabled: !busy,
                  obscureText: !showPassword,
                  autofillHints: [
                    signUp ? AutofillHints.newPassword : AutofillHints.password,
                  ],
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => showPassword = !showPassword),
                      tooltip: showPassword ? 'Hide password' : 'Show password',
                      icon: Icon(
                        showPassword ? Icons.visibility_off : Icons.visibility,
                      ),
                    ),
                  ),
                  validator: (v) => (v ?? '').length < (signUp ? 8 : 1)
                      ? (signUp
                            ? 'Use at least 8 characters.'
                            : 'Enter your password.')
                      : null,
                ),
              ],
              if (signUp) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: confirmPassword,
                  enabled: !busy,
                  obscureText: !showPassword,
                  decoration: const InputDecoration(
                    labelText: 'Confirm password',
                    prefixIcon: Icon(Icons.lock_outline),
                  ),
                  validator: (v) =>
                      v != password.text ? 'Passwords do not match.' : null,
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                style: onboardingPrimary,
                onPressed: !enabled
                    ? null
                    : () {
                        if (form.currentState?.validate() != true) return;
                        final address = email.text.trim();
                        if (reset) {
                          run(
                            () async {
                              try {
                                await auth.resetPasswordForEmail(
                                  address,
                                  redirectTo: CloudService.callback,
                                );
                              } on AuthException catch (e) {
                                if (e.code != 'user_not_found') rethrow;
                              }
                            },
                            'If an account exists, follow the link in your email to set a new password.',
                          );
                        } else if (signUp) {
                          run(
                            () async {
                              await auth.signUp(
                                email: address,
                                password: password.text,
                                emailRedirectTo: CloudService.callback,
                              );
                              if (!mounted) return;
                              password.clear();
                              confirmPassword.clear();
                            },
                            'Verification email sent. Check your inbox and spam folder.',
                          );
                        } else {
                          run(() async {
                            await auth.signInWithPassword(
                              email: address,
                              password: password.text,
                            );
                            if (mounted) password.clear();
                          });
                        }
                      },
                child: Text(
                  reset
                      ? 'Send reset link'
                      : signUp
                      ? 'Create account'
                      : 'Sign in',
                ),
              ),
            ],
          ),
        ),
      ),
      if (!reset)
        TextButton(
          onPressed: enabled && (resendAfter == null)
              ? () {
                  final address = email.text.trim();
                  if (address.isEmpty) {
                    setState(() => message = 'Enter your email address first.');
                    return;
                  }
                  run(
                    () => sendVerification(address),
                    'If confirmation is pending, you’ll receive an email.',
                  );
                }
              : null,
          child: const Text('Resend confirmation email'),
        ),
      if (!signUp && !reset)
        TextButton(
          onPressed: busy ? null : () => switchPage(AccountPage.reset),
          child: const Text('Forgot password?'),
        ),
      if (reset)
        TextButton(
          onPressed: busy ? null : () => switchPage(AccountPage.signIn),
          child: const Text('Back to sign in'),
        ),
    ];
  }

  final password = TextEditingController();
  bool busy = false;
  bool syncFeedback = false;
  String? message;

  CloudService get cloud => widget.cloud;

  Future<void> run(
    Future<void> Function() action, [
    String? success,
    bool forSync = false,
  ]) async {
    setState(() {
      busy = true;
      message = null;
      syncFeedback = forSync;
    });
    try {
      await action();
      if (mounted) setState(() => message = success);
    } catch (e) {
      if (mounted) setState(() => message = cloudError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importPhone() async {
    final data = cloud.store.data;
    final workouts = cloud.store.workouts;
    final routes = workouts.where((w) => w['cardio'] is Map).length;
    final routines = (data['routines'] as Map).length;
    final templates = rows(data['templates']).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sync this phone?'),
        content: Text(
          '${workouts.length} workouts, $routines routines, $templates templates and $routes GPS routes, plus your profile, settings, check-ins and rewards. GPS routes contain precise locations. Supabase stores this data for your MyRoutine account. Unfinished sessions stay on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sync this phone'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await run(cloud.enableSync, null, true);
  }

  Future<void> delete() async {
    final usesGoogle = cloud.googleConfigured && cloud.hasGoogle;
    final entry = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete cloud account?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'This permanently deletes your cloud account and synced records. This phone keeps its local data.',
            ),
            if (usesGoogle)
              const Text('You’ll confirm with Google.')
            else
              TextField(
                controller: entry,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Confirm password',
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, usesGoogle ? 'google' : entry.text),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    // The dialog route can still paint during its exit transition.
    Future<void>.delayed(const Duration(milliseconds: 500), entry.dispose);
    if (value != null && value.isNotEmpty && mounted) {
      await run(() => cloud.deleteAccount(usesGoogle ? null : value));
    }
  }

  @override
  void dispose() {
    cloud.removeListener(onAccountChanged);
    email.dispose();
    password.dispose();
    confirmPassword.dispose();
    resendTimer?.cancel();
    super.dispose();
  }

  Widget accountHeader(User current) {
    final colors = context.colors;
    final displayName = (current.userMetadata?['full_name'] as String?)?.trim();
    final email = current.email;
    final title = displayName?.isNotEmpty == true
        ? displayName!
        : email ?? 'Signed-in account';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.secondaryContainer, colors.surface],
        ),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 49,
            height: 49,
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(Icons.person_rounded, color: colors.onPrimary),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.4),
          ),
          if (email != null && email != title) ...[
            const SizedBox(height: 4),
            Text(email, style: TextStyle(color: context.subtle)),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                cloud.verified
                    ? Icons.verified_outlined
                    : Icons.mark_email_unread_outlined,
                color: cloud.verified
                    ? context.trainingAccent
                    : context.cautionAccent,
                size: 17,
              ),
              Text(
                cloud.verified ? 'Email verified' : 'Email verification needed',
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget verificationCard(User current, bool enabled) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Verify your email',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          'Open the link in your inbox, then return here to check your verification.',
          style: TextStyle(color: context.subtle),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: !enabled
              ? null
              : () => run(() async {
                  await cloud.verifyAgain();
                  if (!cloud.verified) {
                    throw StateError(
                      'Open the link in your email and check again.',
                    );
                  }
                }, 'Your email is verified.'),
          child: const Text('I’ve verified my email'),
        ),
        TextButton(
          onPressed: enabled && (resendAfter?.isBefore(DateTime.now()) ?? true)
              ? () => run(
                  () => sendVerification(current.email!),
                  'Verification email sent.',
                )
              : null,
          child: Text(
            resendAfter == null
                ? 'Resend verification email'
                : 'Resend available in a minute',
          ),
        ),
      ],
    ),
  );

  Widget syncCard(bool enabled) {
    final linked = cloud.owner != null;
    final belongsHere =
        !linked ||
        cloud.storageOwner == null ||
        cloud.owner == cloud.storageOwner;
    final working = cloud.restoring || cloud.syncing || (busy && syncFeedback);
    final issue = !cloud.syncConfigured
        ? 'Cloud sync is unavailable in this build.'
        : (syncFeedback ? message : null) ?? cloud.problem;
    final (status, icon, tone, detail) = switch ((
      belongsHere,
      cloud.online,
      working,
      issue != null,
      linked,
      cloud.synced,
    )) {
      (false, _, _, _, _, _) => (
        'Sync paused',
        Icons.lock_outline,
        context.cautionAccent,
        'Sign in with the account linked to this phone to resume syncing.',
      ),
      (_, false, _, _, _, _) => (
        'Offline',
        Icons.cloud_off_outlined,
        context.subtle,
        'Workouts stay on this phone. Connect to the internet to sync.',
      ),
      (_, _, true, _, _, _) => (
        'Syncing',
        Icons.sync,
        context.trainingAccent,
        'Checking your cloud data.',
      ),
      (_, _, _, true, _, _) => (
        'Needs attention',
        Icons.error_outline,
        context.cautionAccent,
        'Your data is saved on this phone.',
      ),
      (_, _, _, _, false, _) => (
        'Ready to set up',
        Icons.cloud_upload_outlined,
        context.subtle,
        'Restore your workouts, routines, and check-ins when you sign in on another device.',
      ),
      (_, _, _, _, _, true) => (
        'Up to date',
        Icons.cloud_done_outlined,
        context.trainingAccent,
        'Your saved changes are synced.',
      ),
      _ => (
        'Pending',
        Icons.cloud_sync_outlined,
        context.subtle,
        'Sync to upload your latest saved changes.',
      ),
    };
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _AccountIcon(icon: icon, color: tone),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cloud sync',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        style: TextStyle(
                          color: tone,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(detail, style: TextStyle(color: context.subtle)),
          if (issue != null && belongsHere && cloud.online && !working) ...[
            const SizedBox(height: 12),
            _AccountNotice(issue, warning: true),
          ],
          if (working) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (belongsHere) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: enabled && cloud.syncConfigured && !working
                  ? linked
                        ? () => run(cloud.enableSync, null, true)
                        : importPhone
                  : null,
              icon: const Icon(Icons.sync_rounded),
              label: Text(linked ? 'Sync now' : 'Sync this phone'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
          ],
        ],
      ),
    );
  }

  Widget accountActions(bool enabled) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Sign-in & security',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (cloud.googleConfigured)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.account_circle_outlined),
            title: Text(
              cloud.hasGoogle ? 'Google sign-in linked' : 'Link Google sign-in',
            ),
            trailing: cloud.hasGoogle
                ? const Icon(Icons.check_rounded)
                : const Icon(Icons.chevron_right),
            onTap: enabled && !cloud.hasGoogle
                ? () => run(cloud.linkGoogle)
                : null,
          ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.logout_rounded),
          title: const Text('Sign out'),
          onTap: busy ? null : () => run(cloud.signOut),
        ),
        if (cloud.verified) ...[
          const Divider(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            iconColor: context.colors.error,
            textColor: context.colors.error,
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete cloud account'),
            onTap: enabled ? delete : null,
          ),
        ],
      ],
    ),
  );

  Widget recoveryForm(bool enabled) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Set a new password'),
      TextField(
        controller: password,
        obscureText: true,
        autofillHints: const [AutofillHints.newPassword],
        decoration: const InputDecoration(labelText: 'New password'),
      ),
      FilledButton(
        onPressed: enabled
            ? () => run(() async {
                if (password.text.length < 8) {
                  throw StateError('Use at least 8 characters.');
                }
                await cloud.updatePassword(password.text);
                if (mounted) password.clear();
              }, 'Password updated.')
            : null,
        child: const Text('Update password'),
      ),
      if (message case final status?) _AccountNotice(status, warning: false),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('MyRoutine account')),
    body: ListenableBuilder(
      listenable: cloud,
      builder: (context, _) {
        final auth = cloud.auth;
        final current = cloud.user;
        final enabled = !busy && cloud.online;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 510),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              children: [
                if (current == null && page != AccountPage.reset)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: const TrainingHero(height: 134),
                  ),
                if (auth == null) ...[
                  if (cloud.starting)
                    const LinearProgressIndicator()
                  else ...[
                    const Text('Account services could not start.'),
                    TextButton(
                      onPressed: cloud.init,
                      child: const Text('Try again'),
                    ),
                  ],
                ] else if (cloud.recoveryRequired) ...[
                  recoveryForm(enabled),
                ] else if (current == null) ...[
                  ...signedOut(auth, enabled),
                ] else ...[
                  accountHeader(current),
                  const SizedBox(height: 8),
                  if (cloud.verified)
                    syncCard(enabled)
                  else
                    verificationCard(current, enabled),
                  if (busy && !syncFeedback) const LinearProgressIndicator(),
                  if (message case final status? when !syncFeedback)
                    _AccountNotice(status, warning: false),
                  AppearanceOptions(
                    mode: routineThemeMode(cloud.store.data['appearance']),
                    onChanged: (mode) =>
                        cloud.store.update('appearance', mode.name),
                  ),
                  accountActions(enabled),
                ],
                if (current == null) ...[
                  if (auth != null && !cloud.online)
                    const _AccountNotice(
                      'You’re offline. Connect to sign in.',
                      warning: true,
                    ),
                  if (busy) const LinearProgressIndicator(),
                  if (message case final status?)
                    _AccountNotice(status, warning: false),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _AccountIcon extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _AccountIcon({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(icon, color: color, size: 22),
  );
}

class _AccountNotice extends StatelessWidget {
  final String text;
  final bool warning;

  const _AccountNotice(this.text, {required this.warning});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: warning
            ? context.colors.errorContainer
            : context.colors.secondaryContainer,
      ),
      child: Text(
        text,
        style: TextStyle(
          color: warning
              ? context.colors.onErrorContainer
              : context.colors.onSecondaryContainer,
        ),
      ),
    ),
  );
}
