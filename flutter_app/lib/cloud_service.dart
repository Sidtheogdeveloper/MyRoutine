import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud_records.dart';
import 'models.dart';
import 'store.dart';

class CloudService extends ChangeNotifier with WidgetsBindingObserver {
  CloudService(this.store);
  final RoutineStore store;
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://fsaakkbvemeianmqcyzd.supabase.co',
  );
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_28TV5-qxdD_qWecQj43UNg_WTS7U3AX',
  );
  String get _backend => 'supabase-v1:${_syncEndpoint?.host}';
  static const googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '428767909428-go1q9lhubm3nj12dfqq0krt7eds4vmg4.apps.googleusercontent.com',
  );
  static const googleIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
  );
  Future<void>? _googleInitialization;

  static const _glass = bool.fromEnvironment('MYROUTINE_GLASS');
  static const callback = _glass
      ? 'myroutine-glass://auth/callback'
      : 'myroutine://auth/callback';
  bool _googleEnabled = false;
  bool recoveryRequired = false;

  bool get googleConfigured =>
      !_glass &&
      _googleEnabled &&
      googleServerClientId.isNotEmpty &&
      (Platform.isAndroid || (Platform.isIOS && googleIosClientId.isNotEmpty));
  bool get hasGoogle =>
      user?.identities?.any((p) => p.provider == 'google') == true;

  Future<({String idToken, String accessToken})?> _chooseGoogleAccount() async {
    if (!googleConfigured) {
      throw StateError('Google sign-in is not configured for this build.');
    }
    final google = GoogleSignIn.instance;
    try {
      await (_googleInitialization ??= google.initialize(
        serverClientId: googleServerClientId,
        clientId: Platform.isIOS ? googleIosClientId : null,
      ));
    } catch (_) {
      _googleInitialization = null;
      rethrow;
    }
    try {
      const scopes = ['openid', 'email', 'profile'];
      final account = await google.authenticate(scopeHint: scopes);
      final token = account.authentication.idToken;
      if (token == null) {
        throw StateError('Google did not return a sign-in token.');
      }
      final authorization =
          await account.authorizationClient.authorizationForScopes(scopes) ??
          await account.authorizationClient.authorizeScopes(scopes);
      return (idToken: token, accessToken: authorization.accessToken);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  Future<void> signInWithGoogle() async {
    final credential = await _chooseGoogleAccount();
    if (credential == null || _disposed) return;
    await auth!.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: credential.idToken,
      accessToken: credential.accessToken,
    );
    await verifyAgain();
  }

  Future<void> linkGoogle() async {
    final current = user;
    if (current == null || !verified) return;
    final credential = await _chooseGoogleAccount();
    if (credential == null || user?.id != current.id || _disposed) return;
    await auth!.linkIdentityWithIdToken(
      provider: OAuthProvider.google,
      idToken: credential.idToken,
      accessToken: credential.accessToken,
    );
    await verifyAgain();
  }

  Future<void> Function()? beforeSignOut;

  Future<void> signOut() async {
    await beforeSignOut?.call();
    await auth!.signOut();
    if (_googleInitialization != null) {
      try {
        await GoogleSignIn.instance.signOut();
      } on GoogleSignInException {
        // Supabase sign-out already succeeded.
      }
    }
  }

  GoTrueClient? auth;
  String? _resolvedSubject, _resolvedOwner;
  String? get storageOwner =>
      _resolvedSubject == user?.id ? _resolvedOwner : null;
  HttpClient? _http;
  StreamSubscription<AuthState>? _authChanges;
  StreamSubscription<List<ConnectivityResult>>? _networkChanges;
  Timer? _syncTimer, _poll;
  Future<void>? _initializing;
  Future<void>? _linking;
  bool starting = true;
  bool online = false, synced = false, syncing = false;
  bool _disposed = false;
  String? problem;
  String? _seen;

  User? get user => auth?.currentUser;
  bool get verified => user?.emailConfirmedAt != null;
  bool get configured => auth != null;
  String? get owner => store.cloudState['owner'] as String?;
  bool get syncConfigured => _syncEndpoint != null;
  bool get canSync =>
      syncConfigured &&
      verified &&
      !recoveryRequired &&
      owner != null &&
      owner == storageOwner;
  bool get restoring => _linking != null;
  bool deleting = false;

  Uri? get _syncEndpoint {
    final url = Uri.tryParse(supabaseUrl);
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        (url.path.isNotEmpty && url.path != '/') ||
        url.hasQuery ||
        url.hasFragment ||
        !supabasePublishableKey.startsWith('sb_publishable_')) {
      return null;
    }
    return url;
  }

  Future<void> init() => _initializing ??= _start().whenComplete(() {
    _initializing = null;
    starting = false;
    _notify();
  });

  Future<void> _start() async {
    if (configured || _disposed) return;
    starting = true;
    problem = null;
    _notify();
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (!syncConfigured) return;
    try {
      final supabase = await Supabase.initialize(
        url: supabaseUrl,
        anonKey: supabasePublishableKey,
        debug: false,
      );
      if (_disposed) return;
      auth = supabase.client.auth;
      WidgetsBinding.instance.addObserver(this);
      store.addListener(_localChanged);
      _authChanges = auth!.onAuthStateChange.listen(
        (change) {
          if (_resolvedSubject != user?.id) {
            _resolvedSubject = null;
            _resolvedOwner = null;
            synced = false;
          }
          if (change.event == AuthChangeEvent.passwordRecovery) {
            recoveryRequired = true;
          }
          if (change.event == AuthChangeEvent.signedOut) {
            recoveryRequired = false;
          }
          _notify();
          if (!recoveryRequired) unawaited(refresh());
        },
        onError: (Object error) {
          problem = cloudError(error);
          _notify();
        },
      );
      unawaited(_loadProviders());
      final connectivity = Connectivity();
      _networkChanges = connectivity.onConnectivityChanged.listen(_network);
      _network(await connectivity.checkConnectivity());
      if (!_disposed) {
        _poll = Timer.periodic(const Duration(minutes: 2), (_) {
          if (WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed) {
            unawaited(refresh());
          }
        });
      }
    } catch (_) {
      if (!_disposed) {
        problem = 'Supabase could not start.';
        _notify();
      }
    }
  }

  Future<void> _loadProviders() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(
        _syncEndpoint!.resolve('/auth/v1/settings'),
      );
      request.headers.set('apikey', supabasePublishableKey);
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == HttpStatus.ok) {
        _googleEnabled =
            (jsonDecode(body) as Map)['external']?['google'] == true;
        _notify();
      }
    } catch (_) {
      // Email sign-in remains available when provider discovery fails.
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _resolveStorageOwner() async {
    final subject = user?.id;
    if (subject == null || storageOwner != null) return;
    final result = await call('sync_identity', {});
    final resolved = result['owner'];
    if (resolved is! String || resolved.isEmpty) {
      throw const FormatException(
        'Supabase could not resolve the sync account.',
      );
    }
    if (!_disposed && user?.id == subject) {
      _resolvedSubject = subject;
      _resolvedOwner = resolved;
    }
  }

  Future<void> updatePassword(String password) async {
    await auth!.updateUser(UserAttributes(password: password));
    recoveryRequired = false;
    _notify();
    await refresh();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _network(List<ConnectivityResult> values) {
    if (_disposed) return;
    online = values.any((value) => value != ConnectivityResult.none);
    _notify();
    if (online) unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (online && user != null && !verified) {
      unawaited(verifyAgain().catchError((Object _) {}));
    } else {
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    if (_disposed || !online || !verified || recoveryRequired || deleting) {
      return;
    }
    final subject = user?.id;
    try {
      await _resolveStorageOwner();
    } catch (error) {
      if (!_disposed && user?.id == subject) {
        problem = cloudError(error);
        _notify();
      }
      return;
    }
    if (_disposed || user?.id != subject) return;
    if (canSync) {
      _schedule();
    } else if (syncConfigured && verified && _freshDevice && !deleting) {
      final uid = user?.id;
      try {
        problem = null;
        await _link(restoreOnly: true);
      } catch (error) {
        if (!_disposed && user?.id == uid) problem = cloudError(error);
      }
    }
    _notify();
  }

  bool get _freshDevice =>
      owner == null &&
      store.draft == null &&
      store.data['cardioDraft'] == null &&
      syncRecords(store.data).entries.every((record) {
        final value = record.value;
        return switch (record.key) {
          'setting:goal' => value == 4,
          'setting:restSeconds' => value == 90,
          'setting:unit' => value == 'kg',
          'setting:favorites' ||
          'setting:templateCollections' ||
          'setting:reminders' => value is List && value.isEmpty,
          'setting:progression' ||
          'setting:cardioPreferences' => value is Map && value.isEmpty,
          _ => false,
        };
      });

  Future<void> verifyAgain() async {
    final current = user;
    if (current == null || !online) return;
    await auth!.refreshSession();
    await refresh();
    _notify();
  }

  Future<Json> call(
    String name,
    Json payload, {
    Duration timeout = const Duration(seconds: 55),
  }) async {
    if (!online) {
      throw StateError('Connect to the internet to continue.');
    }
    final endpoint = _syncEndpoint;
    if (!syncConfigured || endpoint == null) {
      throw StateError('Supabase cloud sync is not configured in this build.');
    }
    final current = user;
    if (current == null || !verified) {
      throw StateError('Sign in and verify your email to sync.');
    }
    var session = auth!.currentSession;
    if (session?.isExpired == true) {
      session = (await auth!.refreshSession().timeout(timeout)).session;
    }
    final token = session?.accessToken;
    if (_disposed || current.id != user?.id || !online) {
      throw StateError('Sync stopped while the connection or account changed.');
    }
    if (token == null || token.isEmpty) {
      throw StateError('Sign in again to continue syncing.');
    }

    final client = _http ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    final request = await client
        .postUrl(endpoint.replace(pathSegments: ['rest', 'v1', 'rpc', name]))
        .timeout(timeout);
    try {
      if (_disposed || current.id != user?.id || !online) {
        throw StateError(
          'Sync stopped while the connection or account changed.',
        );
      }
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set('apikey', supabasePublishableKey);
      request.write(
        jsonEncode({
          'p_payload': {...payload, 'expectedUid': current.id},
        }),
      );
      final response = await request.close().timeout(timeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        String? code;
        try {
          final error = jsonDecode(body);
          if (error is Map) code = error['code'] as String?;
        } on FormatException {
          // Network proxies may return HTML instead of PostgREST JSON.
        }
        throw _SyncFailure(response.statusCode, code);
      }
      final reply = jsonDecode(body);
      if (reply is! Map<String, dynamic>) {
        throw const FormatException(
          'Supabase returned an invalid sync response.',
        );
      }
      return reply;
    } catch (_) {
      request.abort();
      rethrow;
    }
  }

  Future<Json> communityAction(String action, [Json? data]) async {
    final subject = user?.id;
    if (subject == null || !verified || recoveryRequired || deleting) {
      throw StateError('Sign in with a verified account to use Community.');
    }
    if (!online) throw StateError('Connect to the internet to use Community.');
    try {
      final endpoint = switch (action.split('_').first) {
        'result' => 'community_result_action',
        'thread' => 'community_thread_action',
        _ => 'community_action',
      };
      final result = await Supabase.instance.client
          .rpc(endpoint, params: {'action': action, 'data': data ?? {}})
          .timeout(const Duration(seconds: 45));
      if (_disposed || user?.id != subject) {
        throw StateError('The signed-in account changed.');
      }
      if (result is! Map<String, dynamic>) {
        throw const FormatException('Community returned an invalid response.');
      }
      return result;
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202') {
        throw StateError('Community is not available on this server yet.');
      }
      if (error.code?.startsWith('PT4') == true) {
        throw StateError(error.message);
      }
      if (error.code == '23505') {
        throw StateError('This name or request is already in use.');
      }
      if (error.code?.startsWith('22') == true ||
          error.code == '23514' ||
          error.code == '23502') {
        throw StateError('Check the values and try again.');
      }
      throw StateError('Community could not complete the request. Try again.');
    }
  }

  Future<void> enableSync() async {
    await _resolveStorageOwner();
    final uid = storageOwner;
    if (!verified || uid == null || (owner != null && owner != uid)) {
      throw StateError('This phone data is linked to another account.');
    }
    if (!syncConfigured) {
      throw StateError('Supabase cloud sync is not configured in this build.');
    }
    if (owner == null) {
      await _link(restoreOnly: false);
    } else {
      await sync();
    }
  }

  Future<void> _link({required bool restoreOnly}) async {
    final uid = storageOwner;
    if (uid == null || owner != null || !verified || !online || deleting) {
      return;
    }
    if (_linking case final pending?) {
      await pending;
      if (!restoreOnly && owner == null && uid == storageOwner && !_disposed) {
        await _link(restoreOnly: false);
      }
      return;
    }
    final task = _linkAccount(uid, restoreOnly: restoreOnly);
    _linking = task;
    _notify();
    try {
      await task;
    } finally {
      _linking = null;
      _notify();
    }
  }

  Future<void> _linkAccount(String uid, {required bool restoreOnly}) async {
    final reply = await call('sync_catalog', {'after': 0});
    if (_disposed ||
        uid != storageOwner ||
        owner != null ||
        deleting ||
        (restoreOnly && (!_freshDevice || rows(reply['records']).isEmpty))) {
      return;
    }
    await store.updateCloudState(_state(uid, 0, {}));
    await sync();
  }

  Future<void> deleteAccount(String? password) async {
    final current = user!;
    deleting = true;
    try {
      if (password != null) {
        await auth!.signInWithPassword(
          email: current.email!,
          password: password,
        );
      } else {
        final token = await _chooseGoogleAccount();
        if (token == null || _disposed || user?.id != current.id) return;
        await auth!.signInWithIdToken(
          provider: OAuthProvider.google,
          idToken: token.idToken,
          accessToken: token.accessToken,
        );
      }
      if (_disposed || user?.id != current.id) {
        throw StateError('Choose the account currently linked to MyRoutine.');
      }
      final linkedOwner = storageOwner;
      await call('sync_delete', {}, timeout: const Duration(seconds: 125));
      if (_disposed || user?.id != current.id) return;
      if (owner != null && owner == linkedOwner) {
        await store.updateCloudState({});
      }
      await auth!.signOut(scope: SignOutScope.local);
    } finally {
      deleting = false;
      _notify();
    }
  }

  void _localChanged() {
    if (!canSync || _disposed) return;
    final signature = syncHash(syncRecords(store.data));
    if (_seen == signature) return;
    _seen = signature;
    synced = false;
    _schedule();
  }

  void _schedule() {
    if (_disposed || !online || !canSync || syncing || deleting) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(const Duration(seconds: 2), () => unawaited(sync()));
  }

  Future<void> sync() async {
    if (_disposed || syncing || deleting || !online || !canSync) return;
    final subject = user!.id;
    final uid = storageOwner!;
    void check() {
      if (_disposed ||
          user?.id != subject ||
          storageOwner != uid ||
          owner != uid ||
          !online ||
          deleting) {
        throw StateError(
          'Sync stopped while the connection or account changed.',
        );
      }
    }

    _syncTimer?.cancel();
    syncing = true;
    synced = false;
    problem = null;
    _notify();
    final sameBackend = store.cloudState['backend'] == _backend;
    final baseline = sameBackend
        ? Map<String, dynamic>.from(store.cloudState['known'] as Map? ?? {})
        : <String, dynamic>{};
    var cursor = sameBackend ? integer(store.cloudState['cursor']) : 0;
    try {
      await store.flushWrites();
      while (true) {
        check();
        final page = rows(
          (await call('sync_catalog', {'after': cursor}))['records'],
        );
        if (page.isEmpty) break;
        for (final record in page) {
          check();
          final id = record['id'] as String,
              version = record['version'] as String?;
          final value = (baseline.containsKey(id) && baseline[id] == version)
              ? null
              : await _download(record, check);
          check();
          final local = syncRecords(store.data);
          final old = baseline[id];
          if (!baseline.containsKey(id) || old != version) {
            final localVersion = local[id] == null ? null : syncHash(local[id]);
            mergeRemote(local, id, value, conflict: localVersion != old);
          }
          baseline[id] = version;
          cursor = integer(record['seq']);
          await store.applyCloud(local, _state(uid, cursor, baseline));
        }
      }
      final snapshot = copyJson(syncRecords(store.data));
      for (final id in {...snapshot.keys, ...baseline.keys}) {
        check();
        final value = snapshot[id];
        final version = value == null ? null : syncHash(value);
        if (version == baseline[id]) continue;
        final bytes = value == null ? <int>[] : utf8.encode(jsonEncode(value));
        const chunkSize = 180000;
        var parts = 0;
        for (var start = 0; start < bytes.length; start += chunkSize) {
          check();
          await call('sync_stage', {
            'id': id,
            'version': version,
            'part': parts++,
            'chunk': base64Encode(
              bytes.sublist(start, min(start + chunkSize, bytes.length)),
            ),
          });
        }
        check();
        final result = await call('sync_commit', {
          'id': id,
          'version': version,
          'parts': parts,
          'base': baseline[id],
        });
        check();
        if (result.containsKey('conflict')) {
          final remote = result['conflict'] as Map?;
          final data = remote == null
              ? null
              : await _download(Map<String, dynamic>.from(remote), check);
          check();
          final latest = syncRecords(store.data);
          mergeRemote(latest, id, data, conflict: true);
          baseline[id] = remote?['version'];
          await store.applyCloud(latest, _state(uid, cursor, baseline));
        } else {
          baseline[id] = version;
          await store.updateCloudState(_state(uid, cursor, baseline));
        }
      }
      check();
      synced = !_hasPending(baseline);
      await store.syncReminders();
    } catch (e) {
      if (user?.id == subject) problem = cloudError(e);
    } finally {
      syncing = false;
      _notify();
      if (problem == null && !synced) _schedule();
    }
  }

  Json _state(String uid, int cursor, Map<String, dynamic> baseline) => {
    'owner': uid,
    'backend': _backend,
    'cursor': cursor,
    'known': {...baseline},
  };

  bool _hasPending(Map<String, dynamic> baseline) {
    final local = syncRecords(store.data);
    return {...local.keys, ...baseline.keys}.any(
      (id) => (local[id] == null ? null : syncHash(local[id])) != baseline[id],
    );
  }

  Future<Object?> _download(Json record, VoidCallback check) async {
    final version = record['version'] as String?;
    if (version == null) return null;
    final bytes = <int>[];
    for (var part = 0; part < integer(record['parts']); part++) {
      check();
      final reply = await call('sync_read', {
        'id': record['id'],
        'version': version,
        'part': part,
      });
      bytes.addAll(base64Decode(reply['chunk'] as String));
    }
    if (sha256.convert(bytes).toString() != version) {
      throw const FormatException('Cloud record could not be verified.');
    }
    return jsonDecode(utf8.decode(bytes));
  }

  @override
  void dispose() {
    _disposed = true;
    _http?.close(force: true);
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_localChanged);
    _syncTimer?.cancel();
    _poll?.cancel();
    unawaited(_authChanges?.cancel());
    unawaited(_networkChanges?.cancel());
    super.dispose();
  }
}

class _SyncFailure implements Exception {
  const _SyncFailure(this.status, this.code);
  final int status;
  final String? code;
}

String cloudError(Object error) {
  if (error is TimeoutException || error is SocketException) {
    return 'The service could not be reached. Check your connection and try again.';
  }
  if (error is GoogleSignInException) {
    return 'Google sign-in could not start. Check your connection and try again.';
  }
  if (error is _SyncFailure) {
    return switch ((error.status, error.code)) {
      (401, _) =>
        'Supabase could not verify your session. Sign in again and retry.',
      (403, _) => 'Cloud access was denied. Verify your email and check that you’re using the account linked to this phone.',
      (404, 'PT404') =>
        'A record changed on another device during sync. Try again.',
      (404, _) => 'Supabase sync is unavailable for this build. Your data stays on this phone.',
      (409, _) =>
        'Cloud data changed or the account is being deleted. Try again.',
      (429, _) =>
        'Cloud sync reached a usage or storage limit. Try again later.',
      (_, '22023') =>
        'Some local data could not be synced. Your data stays on this phone.',
      _ => 'Supabase could not complete the request. Try again.',
    };
  }
  if (error is AuthException) {
    return switch (error.code) {
      'email_not_confirmed' =>
        'Confirm your email using the link in your inbox, then sign in.',
      'over_email_send_rate_limit' =>
        'Too many emails requested. Wait a minute and try again.',
      'invalid_credentials' => 'Check your email and password. If you used the previous login, create a Supabase account using the same email.',
      'weak_password' => 'Choose a stronger password.',
      'email_address_invalid' => 'Enter a valid email address.',
      'credential-already-in-use' ||
      'account-exists-with-different-credential' => 'That Google account is already associated with a sign-in. Use your existing sign-in method first.',
      'user-mismatch' => 'Choose the Google account linked to MyRoutine.',
      'operation-not-allowed' =>
        'Google sign-in is unavailable for this project.',
      'user_already_exists' => 'This email already has an account.',
      _ => 'Could not complete sign-in. Check your details and try again.',
    };
  }
  if (error is StateError) return error.message;
  if (error is FormatException) return error.message;
  return 'Something went wrong. Try again.';
}
