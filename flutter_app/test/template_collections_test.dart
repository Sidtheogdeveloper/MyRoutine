import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myroutine/backup_validation.dart';
import 'package:myroutine/cloud_records.dart';
import 'package:myroutine/community_sharing.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/templates.dart';

class _CollectionStore extends RoutineStore {
  @override
  Future<void> save() async => notifyListeners();
}

void main() {
  test('Collections survive cloud materialization and reject malformed backup data', () {
    final store = _CollectionStore();
    addTearDown(store.dispose);
    store.data['templateCollections'] = [
      {
        'id': 'favorite',
        'name': 'Favorites',
        'templates': [7],
      },
    ];
    final records = syncRecords(store.data);
    expect(
      records['setting:templateCollections'],
      store.data['templateCollections'],
    );
    final restored = materializeSynced(store.data, records);
    validateBackupData(restored);
    expect(restored['templateCollections'], store.data['templateCollections']);
    restored['templateCollections'] = [
      {
        'id': 'bad',
        'name': 'Invalid',
        'templates': ['not-an-id'],
      },
    ];
    expect(() => validateBackupData(restored), throwsFormatException);
  });

  testWidgets('Collections filter bookmarks and can be renamed', (
    tester,
  ) async {
    final store = _CollectionStore();
    addTearDown(store.dispose);
    store.data['templates'] = [
      {'id': 7, 'name': 'Upper body', 'entries': []},
      {'id': 8, 'name': 'Leg day', 'entries': []},
    ];
    store.data['templateCollections'] = [
      {
        'id': 'saved',
        'name': 'Favorites',
        'templates': [7],
      },
    ];
    await tester.pumpWidget(MaterialApp(home: TemplatesScreen(store: store)));
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Upper body'), findsOneWidget);
    expect(find.text('Leg day'), findsNothing);
    await tester.tap(find.byTooltip('Collection options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Quick workouts');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(
      rows(store.data['templateCollections']).single['name'],
      'Quick workouts',
    );
    expect(find.text('Quick workouts'), findsOneWidget);
    await tester.tap(find.text('Collections'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(
      rows(store.data['templateCollections']).single['templates'],
      isEmpty,
    );
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Save templates to this collection using their bookmark button.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Re-sharing a saved workout sends the server source reference', (
    tester,
  ) async {
    final store = _CollectionStore();
    addTearDown(store.dispose);
    Json? sent;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => shareWorkoutTemplate(
                context,
                store: store,
                recipient: {'id': 'recipient', 'handle': 'friend'},
                template: {
                  'id': 7,
                  'name': 'Adapted workout',
                  'entries': [],
                  'communityShareId': 'original-share',
                  'communityCreatorHandle': 'original_creator',
                },
                action: (name, [data]) async {
                  if (name == 'search_template_recipients') {
                    return {
                      'people': [
                        {
                          'id': 'recipient',
                          'handle': 'friend',
                          'can_receive': true,
                        },
                      ],
                    };
                  }
                  expect(name, 'send_template');
                  sent = data;
                  return {'id': 'new-share'};
                },
              ),
              child: const Text('Share'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.text('Saved from @original_creator'), findsOneWidget);
    await tester.tap(find.text('Send workout'));
    await tester.pumpAndSettle();
    expect(sent?['source_template'], 'original-share');
    expect(sent?.containsKey('attribution'), isFalse);
  });
}
