# Street-map provider

Status: OpenStreetMap was explicitly approved by the user and is enabled in version 2.4.1. Tiles load only when the user opens the street-map screen.

Provider: OpenStreetMap public raster tiles at `https://tile.openstreetmap.org/{z}/{x}/{y}.png`.

Opening a street map discloses the viewer's IP address and requested map tile coordinates (the viewed geographic area) to OpenStreetMap. The app does not upload the workout database, the complete route file, profile, or notes. The offline route trace remains available without any map-provider connection. Recording GPS does not itself open a street map.

The integration identifies itself as MyRoutine with the project's GitHub contact URL, displays linked OpenStreetMap attribution, honors HTTP tile cache headers through flutter_map's built-in disk cache (100 MB target), and uses no pan-prefetch buffer. It offers no bulk map downloads or prefetching. Tiles are provided on a best-effort basis; a tile failure shows a connection message and leaves GPS recording and the route overlay unaffected. Active routes update on the map while recording, preserving gaps between segments. Saved cardio sessions also have a Street map button.

Reference: https://operations.osmfoundation.org/policies/tiles/
