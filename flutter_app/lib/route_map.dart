import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'cardio_tracker.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';

const streetTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const streetUserAgent =
    'MyRoutine/2.4 (https://github.com/Sidtheogdeveloper/MyRoutine)';

List<List<LatLng>> mapSegments(List<Json> points) {
  final groups = <List<LatLng>>[];
  for (var i = 0; i < points.length; i++) {
    if (i == 0 || points[i]['segment'] != points[i - 1]['segment']) {
      groups.add([]);
    }
    groups.last.add(LatLng(number(points[i]['lat']), number(points[i]['lon'])));
  }
  return groups;
}

class RouteMapScreen extends StatefulWidget {
  const RouteMapScreen({
    super.key,
    required this.points,
    this.tracker,
    this.tileProvider,
  });
  final List<Json> points;
  final CardioTracker? tracker;

  /// An injectable provider keeps widget tests entirely offline.
  final TileProvider? tileProvider;
  @override
  State<RouteMapScreen> createState() => _RouteMapScreenState();
}

class _RouteMapScreenState extends State<RouteMapScreen> {
  final controller = MapController();
  late final provider =
      widget.tileProvider ??
      NetworkTileProvider(
        headers: {'User-Agent': streetUserAgent},
        // Propagate tile errors to the banner; the map layer handles them.
        silenceExceptions: false,
        cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
          maxCacheSize: 100000000,
        ),
      );
  bool unavailable = false, errorPending = false;
  List<Json> get points => widget.tracker?.track?.points ?? widget.points;
  @override
  void initState() {
    super.initState();
    widget.tracker?.addListener(refresh);
  }

  void refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.tracker?.removeListener(refresh);
    controller.dispose();
    super.dispose();
  }

  void tileFailed() {
    if (unavailable || errorPending) return;
    errorPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          unavailable = true;
          errorPending = false;
        });
      }
    });
  }

  Future<void> attribution() async {
    try {
      await RoutineStore.channel.invokeMethod('openMapCopyright');
    } catch (_) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('OpenStreetMap attribution'),
          content: const SelectableText(
            '© OpenStreetMap contributors\nMap data is available under the Open Database License.\nhttps://www.openstreetmap.org/copyright',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = points, groups = mapSegments(route);
    final coordinates = groups.expand((g) => g).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Street map'),
        actions: [
          IconButton(
            tooltip: 'Fit route',
            icon: const Icon(Icons.fit_screen),
            onPressed: coordinates.isEmpty
                ? null
                : () => controller.fitCamera(
                    CameraFit.coordinates(
                      coordinates: coordinates,
                      padding: const EdgeInsets.all(40),
                      maxZoom: 17,
                    ),
                  ),
          ),
          IconButton(
            tooltip: 'Latest point',
            icon: const Icon(Icons.my_location),
            onPressed: coordinates.isEmpty
                ? null
                : () => controller.move(coordinates.last, 17),
          ),
        ],
      ),
      body: Column(
        children: [
          if (unavailable)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Map tiles are unavailable. Check your connection. GPS recording and the offline route trace still work.',
              ),
            ),
          Expanded(
            child: coordinates.isEmpty
                ? const Center(
                    child: Text('Record GPS points to view a street map.'),
                  )
                : FlutterMap(
                    mapController: controller,
                    options: MapOptions(
                      initialCenter: coordinates.first,
                      initialZoom: 16,
                      maxZoom: 19,
                      backgroundColor: const Color(0xFFECEBE7),
                      initialCameraFit: CameraFit.coordinates(
                        coordinates: coordinates,
                        padding: const EdgeInsets.all(40),
                        maxZoom: 17,
                      ),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: streetTileUrl,
                        userAgentPackageName: 'com.example.myroutine',
                        tileProvider: provider,
                        panBuffer: 0,
                        keepBuffer: 1,
                        errorTileCallback: (_, _, _) => tileFailed(),
                      ),
                      PolylineLayer(
                        polylines: [
                          for (final group in groups)
                            if (group.length > 1)
                              Polyline(
                                points: group,
                                strokeWidth: 5,
                                color: const Color(0xFF426900),
                                borderStrokeWidth: 2,
                                borderColor: Colors.white,
                              ),
                        ],
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: coordinates.first,
                            width: 24,
                            height: 24,
                            child: Icon(
                              Icons.circle,
                              color: context.insightAccent,
                              size: 22,
                            ),
                          ),
                          Marker(
                            point: coordinates.last,
                            width: 32,
                            height: 32,
                            child: const Icon(
                              Icons.location_on,
                              color: Color(0xFF355700),
                              size: 32,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                children: [
                  TextButton(
                    onPressed: attribution,
                    child: const Text('© OpenStreetMap contributors'),
                  ),
                  Text(
                    'Online map tiles share your IP address and viewed area with OpenStreetMap. Return to Cardio for the offline route trace.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: context.subtle),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class StreetMapButton extends StatelessWidget {
  const StreetMapButton({super.key, required this.points, this.tracker});
  final List<Json> points;
  final CardioTracker? tracker;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: OutlinedButton.icon(
      icon: const Icon(Icons.map_outlined),
      label: const Text('Street map · OpenStreetMap'),
      onPressed: points.isEmpty
          ? null
          : () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => RouteMapScreen(
                  points: points.map(copyJson).toList(),
                  tracker: tracker,
                ),
              ),
            ),
    ),
  );
}
