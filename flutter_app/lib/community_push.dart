import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_service.dart';

/// Manages this installation's opt-in independently of workout backups.
class CommunityPush extends ChangeNotifier {
  CommunityPush(this.cloud);

  static const _consentKey = 'myroutine.community.push.consent';
  static const _tokenOwnerKey = 'myroutine.community.push.tokenOwner';
  static const _requestLimit = Duration(seconds: 8);
  static final _notificationId = RegExp(r'^[1-9][0-9]{0,18}$');

  final CloudService cloud;
  late final SharedPreferencesAsync _preferences = SharedPreferencesAsync();
  FirebaseMessaging? _messaging;
  StreamSubscription<RemoteMessage>? _notificationOpens;
  StreamSubscription<RemoteMessage>? _foregroundMessages;
  StreamSubscription<String>? _tokenRefresh;
  Future<void> _queue = Future.value();
  String? _consentingAccount, _tokenOwner, _registeredToken, _pendingId;
  String? _foregroundId;
  ({String? subject, bool online})? _lastState;
  bool _disposed = false, _busy = false, _signingOut = false;
  bool _deliveryScheduled = false;
  String? problem;

  bool get supported =>
      !const bool.fromEnvironment('MYROUTINE_GLASS') &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String? get _subject =>
      cloud.verified && !cloud.recoveryRequired && !cloud.deleting
      ? cloud.user?.id
      : null;
  bool get available => _messaging != null;
  bool get canChange => available && _subject != null && cloud.online;
  bool get busy => _busy;
  bool get enabled => _subject != null && _subject == _consentingAccount;
  bool get registered => enabled && _registeredToken != null;

  Future<void> start() async {
    if (!supported) return;
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      _consentingAccount = await _preferences.getString(_consentKey);
      _tokenOwner = await _preferences.getString(_tokenOwnerKey);
      if (_disposed) return;
      _messaging = messaging;
      cloud.addListener(_accountChanged);
      cloud.beforeSignOut = _prepareSignOut;
      _notificationOpens = FirebaseMessaging.onMessageOpenedApp.listen(_open);
      _foregroundMessages = FirebaseMessaging.onMessage.listen((message) {
        if (!enabled || _signingOut) return;
        _foregroundId = _validatedId(message);
        _notify();
      });
      // The Community worker currently addresses HTTP v1 registration tokens.
      // ignore: deprecated_member_use
      _tokenRefresh = messaging.onTokenRefresh.listen((_) => refresh());
      _accountChanged();
      _open(await messaging.getInitialMessage());
    } catch (_) {
      _notify();
    }
  }

  void _open(RemoteMessage? message) {
    final id = _validatedId(message);
    if (id != null) {
      _pendingId = id;
      _notify();
    }
  }

  static String? _validatedId(RemoteMessage? message) {
    final id = message?.data['notification_id'];
    return id is String &&
            _notificationId.hasMatch(id) &&
            int.tryParse(id) != null
        ? id
        : null;
  }

  String? takePendingNotification() {
    if (_subject == null || !cloud.online) return null;
    final id = _pendingId;
    _pendingId = null;
    return id;
  }

  String? takeForegroundNotification() {
    final id = _foregroundId;
    _foregroundId = null;
    return enabled ? id : null;
  }

  void _accountChanged() {
    if (cloud.starting) return;
    final state = (subject: _subject, online: cloud.online);
    if (state == _lastState) return;
    _lastState = state;
    _notify();
    refresh();
  }

  Future<void> _run(Future<void> Function() operation) {
    final result = _queue.then((_) async {
      if (!_disposed) await operation();
    });
    _queue = result.catchError((Object _) {});
    return result;
  }

  void refresh() {
    if (!available || _signingOut || cloud.starting || !cloud.online) return;
    unawaited(
      _run(() async {
        try {
          if (_signingOut) return;
          await _syncRegistration();
        } catch (_) {
          if (enabled) problem = 'Phone alerts could not connect. Try again.';
        } finally {
          _notify();
        }
      }),
    );
  }

  Future<void> change(bool value) async {
    final subject = _subject;
    if (subject == null || !canChange || _busy) return;
    _busy = true;
    problem = null;
    _notify();
    try {
      await _run(() async {
        if (_subject != subject || _signingOut) return;
        if (value) {
          final permission = await _messaging!.requestPermission();
          if (_subject != subject || _signingOut) return;
          if (!_allowed(permission)) {
            problem = 'Allow MyRoutine notifications in your phone settings.';
            return;
          }
          await _preferences.setString(_consentKey, subject);
          _consentingAccount = subject;
        } else {
          await _clearConsent();
        }
        await _syncRegistration();
      });
    } catch (_) {
      problem = 'Phone alerts could not connect. Try again.';
    } finally {
      _busy = false;
      _notify();
    }
  }

  static bool _allowed(NotificationSettings settings) =>
      settings.authorizationStatus == AuthorizationStatus.authorized ||
      settings.authorizationStatus == AuthorizationStatus.provisional;

  Future<void> _syncRegistration() async {
    final messaging = _messaging!;
    final subject = _subject;
    if (!cloud.online) return;
    if (_consentingAccount != null && _consentingAccount != subject) {
      await _clearConsent();
    }
    if (_tokenOwner != null && (!enabled || _tokenOwner != subject)) {
      await _removeRegistration();
    }
    if (!enabled || _subject != subject || subject == null || _signingOut) {
      return;
    }
    if (!_allowed(await messaging.getNotificationSettings())) {
      problem = 'Allow MyRoutine notifications in your phone settings.';
      if (_tokenOwner != null) await _removeRegistration();
      return;
    }
    // Record who requested this token even if the app closes during registration.
    await _preferences.setString(_tokenOwnerKey, subject);
    _tokenOwner = subject;
    final token = await _token(messaging);
    if (token == null) {
      problem = 'Phone notification setup is pending. Try again shortly.';
      return;
    }
    if (_subject != subject || _signingOut || _disposed) return;
    if (_registeredToken != token || !_deliveryScheduled) {
      final result = await cloud
          .communityAction('notification_register_device', {'token': token})
          .timeout(_requestLimit);
      _deliveryScheduled = result['delivery_scheduled'] == true;
    }
    if (_subject == subject && !_signingOut) {
      _registeredToken = token;
      problem = _deliveryScheduled
          ? null
          : 'Phone alert delivery is awaiting setup.';
    }
  }

  Future<String?> _token(FirebaseMessaging messaging) async {
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        await messaging.getAPNSToken() == null) {
      return null;
    }
    // ignore: deprecated_member_use
    return messaging.getToken().timeout(_requestLimit);
  }

  Future<void> _clearConsent() async {
    _consentingAccount = null;
    await _preferences.remove(_consentKey);
  }

  Future<void> _removeRegistration() async {
    final messaging = _messaging!;
    final owner = _tokenOwner;
    _registeredToken = null;
    _deliveryScheduled = false;
    if (owner != null && owner == _subject && cloud.online) {
      try {
        final token = await _token(messaging);
        if (token != null && _subject == owner) {
          await cloud
              .communityAction('notification_unregister_device', {
                'token': token,
              })
              .timeout(const Duration(seconds: 3));
        }
      } catch (_) {
        // Invalidating the provider token also stops its delivery.
      }
    }
    // ignore: deprecated_member_use
    await messaging.deleteToken().timeout(_requestLimit);
    await _preferences.remove(_tokenOwnerKey);
    _tokenOwner = null;
  }

  Future<void> _prepareSignOut() async {
    _signingOut = true;
    _pendingId = null;
    _foregroundId = null;
    try {
      await _run(() async {
        await _clearConsent();
        if (_tokenOwner != null && cloud.online) await _removeRegistration();
      }).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Keep the cleanup marker so the next online session can retry.
    } finally {
      _signingOut = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cloud.removeListener(_accountChanged);
    cloud.beforeSignOut = null;
    unawaited(_notificationOpens?.cancel());
    unawaited(_foregroundMessages?.cancel());
    unawaited(_tokenRefresh?.cancel());
    super.dispose();
  }
}
