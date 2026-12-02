import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/cloud_records.dart';
import 'package:myroutine/cloud_service.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';

class _Store extends RoutineStore {
  @override
  Future<void> save() async => notifyListeners();
}

class _User implements User {
  _User(this.id, {bool emailVerified = true})
    : emailConfirmedAt = emailVerified ? 'verified' : null;

  @override
  final String id;

  @override
  final String? emailConfirmedAt;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth implements GoTrueClient {
  _Auth(this.currentUser);

  @override
  User? currentUser;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Device extends CloudService {
  _Device(super.store, this.server, String uid, {bool verified = true})
    : identity = _Auth(_User(uid, emailVerified: verified)) {
    auth = identity;
    online = true;
  }

  final _Server server;
  final _Auth identity;
  final calls = <(String, Json)>[];

  @override
  String? get storageOwner => user?.id;

  @override
  bool get syncConfigured => true;

  @override
  Future<Json> call(
    String name,
    Json payload, {
    Duration timeout = const Duration(seconds: 55),
  }) async {
    calls.add((name, payload));
    return server.call(identity.currentUser!.id, name, payload);
  }
}

class _Server {
  final records = <String, Map<String, Json>>{};
  final pieces = <(String, String, String, int), String>{};
  var sequence = 0;

  Json call(String uid, String name, Json payload) {
    final account = records.putIfAbsent(uid, () => {});
    final id = payload['id'] as String?;
    final version = payload['version'] as String?;
    switch (name) {
      case 'sync_catalog':
        final ordered = account.values.toList()
          ..sort((a, b) => integer(a['seq']).compareTo(integer(b['seq'])));
        return {
          'records': ordered
              .where((row) => integer(row['seq']) > integer(payload['after']))
              .take(2)
              .toList(),
        };
      case 'sync_stage':
        pieces[(uid, id!, version!, payload['part'] as int)] =
            payload['chunk'] as String;
        return {};
      case 'sync_read':
        return {'chunk': pieces[(uid, id!, version!, payload['part'] as int)]!};
      case 'sync_commit':
        final old = account[id];
        if (old?['version'] == version) return {'record': old};
        if (old?['version'] != payload['base']) return {'conflict': old};
        final partCount = payload['parts'] as int;
        final bytes = [
          for (var i = 0; i < partCount; i++)
            ...base64Decode(pieces[(uid, id!, version!, i)]!),
        ];
        if (version != null) {
          expect(syncHash(jsonDecode(utf8.decode(bytes))), version);
        }
        return {
          'record': account[id!] = {
            'id': id,
            'version': version,
            'parts': partCount,
            'seq': ++sequence,
            'length': bytes.length,
          },
        };
      default:
        throw StateError('Unexpected RPC $name');
    }
  }
}

Json _workout(int id, String name) => {
  'id': id,
  'name': name,
  'date': 1794744000000,
  'duration': 1800,
  'entries': [
    {
      'id': 1,
      'name': 'Bench press',
      'sets': [
        {'reps': 8, 'weight': 55, 'complete': true},
      ],
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _Device device(_Server server, String uid, {bool verified = true}) {
    final store = _Store();
    final result = _Device(store, server, uid, verified: verified);
    addTearDown(store.dispose);
    addTearDown(result.dispose);
    return result;
  }

  test('same account restores local data on a fresh device while drafts stay local', () async {
    final server = _Server();
    final phone = device(server, 'same-firebase-uid');
    final tablet = device(server, 'same-firebase-uid');
    final workout = _workout(17, 'Training session');
    final routine = {'name': 'Monday', 'rest': false, 'entries': []};
    phone.store.data['workouts'] = [workout];
    phone.store.data['routines'] = {'1': routine};
    phone.store.data['templates'] = [
      {'id': 23, 'name': 'Push day', 'entries': []},
    ];
    phone.store.data['templateCollections'] = [
      {'id': 'favorites', 'name': 'Favorites', 'templates': [23]},
    ];
    phone.store.data['draft'] = _workout(18, 'Unfinished session');

    await phone.enableSync();
    expect(phone.problem, isNull);
    expect(phone.synced, isTrue);
    expect(server.records['same-firebase-uid']!.keys, contains('workout:17'));
    expect(
      server.records['same-firebase-uid']!.keys,
      isNot(contains('workout:18')),
    );

    await tablet.refresh();
    await tablet.sync();
    expect(tablet.owner, 'same-firebase-uid');
    expect(tablet.problem, isNull);
    expect(tablet.store.workouts, [workout]);
    expect(tablet.store.routine(1), routine);
    expect(
      tablet.store.data['templateCollections'],
      phone.store.data['templateCollections'],
    );
    expect(tablet.store.data['templates'], phone.store.data['templates']);
    expect(tablet.store.draft, isNull);
    expect(phone.store.draft?['name'], 'Unfinished session');
  });

  test(
    'saved holds with no recorded duration sync without touching local drafts',
    () async {
      final server = _Server();
      final phone = device(server, 'legacy-hold-owner');
      final tablet = device(server, 'legacy-hold-owner');
      final timedEntries = [
        {
          'id': 2,
          'name': 'Plank',
          'type': 'Isometric',
          'sets': [
            {'reps': 8, 'complete': true},
            {'reps': 8, 'complete': true, 'seconds': 0},
            {'reps': 0, 'complete': true, 'seconds': 45},
          ],
        },
      ];
      final legacyWorkout = _workout(21, 'Imported plank session')
        ..['entries'] = timedEntries;
      final draft = copyJson(legacyWorkout)
        ..['id'] = 22
        ..['name'] = 'Unfinished plank session';
      phone.store.data['workouts'] = [legacyWorkout];
      phone.store.data['draft'] = draft;

      expect(
        () => validateEntries(timedEntries, saved: true),
        throwsFormatException,
      );
      expect(
        () => validateEntries(
          [
            {
              ...timedEntries.first,
              'sets': [
                {'reps': 0, 'complete': true, 'seconds': -1},
              ],
            },
          ],
          saved: true,
          allowUnrecordedHold: true,
        ),
        throwsFormatException,
      );

      await phone.enableSync();
      await phone.sync();
      expect(phone.problem, isNull);
      expect(phone.synced, isTrue);
      expect(phone.store.draft, draft);

      await tablet.refresh();
      expect(tablet.problem, isNull);
      expect(tablet.synced, isTrue);
      expect(tablet.store.workouts, [legacyWorkout]);
      expect(tablet.store.draft, isNull);
    },
  );

  test(
    'offline edits and unverified or different accounts never sync owner data',
    () async {
      final server = _Server();
      final phone = device(server, 'owner-firebase-uid');
      final other = device(server, 'different-firebase-uid');
      final unverified = device(server, 'owner-firebase-uid', verified: false);
      phone.store.data['workouts'] = [_workout(1, 'Private session')];
      await phone.enableSync();
      expect(phone.problem, isNull);
      phone.calls.clear();

      phone.online = false;
      phone.store.data['workouts'] = [_workout(1, 'Offline edit')];
      await phone.refresh();
      await phone.sync();
      expect(phone.calls, isEmpty);
      expect(phone.store.workouts.single['name'], 'Offline edit');
      await unverified.refresh();
      await unverified.sync();
      expect(unverified.calls, isEmpty);
      await other.refresh();
      await other.sync();
      expect(other.store.workouts, isEmpty);

      phone.online = true;
      phone.identity.currentUser = _User('different-firebase-uid');
      expect(phone.canSync, isFalse);
      await phone.refresh();
      await phone.sync();
      await expectLater(phone.enableSync(), throwsStateError);
      expect(phone.calls, isEmpty);
      expect(server.records['different-firebase-uid'], isEmpty);
    },
  );

  test(
    'switching from an old sync backend resets its cursor and baseline',
    () async {
      final server = _Server();
      final phone = device(server, 'existing-firebase-uid');
      final workout = _workout(44, 'Preexisting offline session');
      phone.store.data['workouts'] = [workout];
      phone.store.cloudState = {
        'owner': 'existing-firebase-uid',
        'cursor': 9999,
        'known': {'workout:44': syncHash(workout)},
      };

      await phone.sync();
      expect(phone.problem, isNull);
      expect(phone.store.workouts, [workout]);
      final (operation, payload) = phone.calls.first;
      expect(operation, 'sync_catalog');
      expect(payload, {'after': 0});
      expect(
        server.records['existing-firebase-uid']!['workout:44']?['version'],
        syncHash(workout),
      );
      expect(
        phone.store.cloudState['backend'],
        'supabase-v1:${Uri.parse(CloudService.supabaseUrl).host}',
      );
    },
  );
}
