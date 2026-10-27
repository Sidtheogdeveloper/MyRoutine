import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:myroutine/cardio_data.dart';
import 'package:myroutine/cardio_tracker.dart';
import 'package:myroutine/models.dart';
import 'package:myroutine/route_map.dart';
import 'package:myroutine/store.dart';
import 'package:myroutine/theme.dart';

class LocalTiles extends TileProvider {
  LocalTiles({this.fail = false});
  final bool fail;
  int requests = 0;
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    requests++;
    return fail
        ? const FailedTile()
        : MemoryImage(TileProvider.transparentImage);
  }
}

class FailedTile extends ImageProvider<FailedTile> {
  const FailedTile();
  @override
  Future<FailedTile> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(FailedTile key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
        Future<ImageInfo>.error(StateError('Tile unavailable')),
      );
}

Json point(double lon, int time, int segment) => {
  'lat': 12.97,
  'lon': lon,
  'time': time,
  'accuracy': 5.0,
  'segment': segment,
};

class MapStore extends RoutineStore {
  @override
  Future<void> save() async {
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Map routes keep pause and signal-loss segments separate', () {
    final groups = mapSegments([
      point(77.59, 1000, 0),
      point(77.5901, 6000, 0),
      point(77.60, 12000, 1),
    ]);
    expect(groups.map((g) => g.length), [2, 1]);
    expect(groups.first.last.longitude, 77.5901);
  });
  testWidgets('Empty map never loads tiles and the entry button is disabled', (
    tester,
  ) async {
    final tiles = LocalTiles();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: const StreetMapButton(points: [])),
      ),
    );
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNull,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: RouteMapScreen(points: const [], tileProvider: tiles),
      ),
    );
    expect(
      find.text('Record GPS points to view a street map.'),
      findsOneWidget,
    );
    expect(find.byType(TileLayer), findsNothing);
    expect(tiles.requests, 0);
  });
  testWidgets(
    'Street map renders route, controls and attribution using local tiles',
    (tester) async {
      final tiles = LocalTiles();
      var attributionOpened = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(RoutineStore.channel, (call) async {
            attributionOpened = call.method == 'openMapCopyright';
            return null;
          });
      await tester.pumpWidget(
        MaterialApp(
          theme: routineTheme(),
          home: RouteMapScreen(
            points: [
              point(77.59, 1000, 0),
              point(77.5901, 6000, 0),
              point(77.60, 12000, 1),
            ],
            tileProvider: tiles,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tiles.requests, greaterThan(0));
      expect(
        tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines,
        hasLength(1),
      );
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers,
        hasLength(2),
      );
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      await tester.tap(find.byTooltip('Fit route'));
      await tester.pump();
      await tester.tap(find.byTooltip('Latest point'));
      await tester.pump();
      await tester.tap(find.text('© OpenStreetMap contributors'));
      await tester.pump();
      expect(attributionOpened, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(RoutineStore.channel, null);
    },
  );
  testWidgets('Failed map tiles show a message while the route stays visible', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: RouteMapScreen(
          points: [point(77.59, 1000, 0)],
          tileProvider: LocalTiles(fail: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Map tiles are unavailable.'), findsOneWidget);
    expect(find.byType(MarkerLayer), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('An open map updates when the active route grows', (
    tester,
  ) async {
    final tracker = CardioTracker(MapStore());
    tracker.track = CardioTrack('Running', 1000)..addFix(point(77.59, 1000, 0));
    await tester.pumpWidget(
      MaterialApp(
        home: RouteMapScreen(
          points: tracker.track!.points,
          tracker: tracker,
          tileProvider: LocalTiles(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tracker.track!.addFix(point(77.5901, 6000, 0));
    tracker.notifyActivityChanged();
    await tester.pumpAndSettle();
    final markers = tester
        .widget<MarkerLayer>(find.byType(MarkerLayer))
        .markers;
    expect(markers.last.point.longitude, 77.5901);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    tracker.dispose();
  });
}
