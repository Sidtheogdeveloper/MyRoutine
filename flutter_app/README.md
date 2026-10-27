# MyRoutine

Flutter app for Android and iOS. See [conversion documentation](../FLUTTER_MIGRATION.md) for features, migration, build instructions, validation and release limitations.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

On this Windows workspace, use `tools/build-apk.ps1` for the local SDK.

Cardio (2.3.0): a dedicated tab records outdoor running, walking, cycling and hiking with GPS distance, recording time, average pace/speed and an offline route trace. Start requires precise location; Android uses a location foreground service and ongoing notification for screen-off recording. Pause, Finish and Discard stop location updates. Progress is checkpointed every five seconds and recovered as paused after process termination. Routes are stored locally and included in full JSON backups. iOS location configuration is included but requires Mac/device verification.

Training features (2.4.0): hold stopwatch and minutes/seconds entry; optional cardio goals, kilometre splits and device audio cues; personal bests; workout search/date filters; weekly training reminders. Version 2.4.1 adds approved OpenStreetMap street maps for live and saved cardio routes, with attribution, cached tiles, live route updates and an offline route-trace alternative. Map tiles load only when opening the map. See `../MAP_PROVIDER_PLAN.md`. iOS background audio, reminders and map integration require macOS/device verification.
