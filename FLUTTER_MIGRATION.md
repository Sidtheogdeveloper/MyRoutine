# MyRoutine Flutter conversion

The Android and iOS app lives in `flutter_app/`. The original Java source remains available in Git history. Flutter still imports existing Java-era workout data on Android.

## Included

- Home, Train, Progress, Quests, and You; onboarding and editable athlete profiles.
- Offline SQLite persistence, 397 exercises, metadata, search/filtering, favorites, and custom exercises.
- Freestyle and Push/Pull/Legs/Full body presets; weekday routines, rest days, sets/reps targets, exercise ordering, routine copying, and reusable workout templates with copy-to-day actions.
- Set logging, previous performance, checked sets, Working/Warm-up/Drop set/Failure labels, RPE, notes, elapsed time, exercise/set removal, rest timers, haptics, wake lock, recoverable drafts, pause/resume, and completion summaries.
- Superset groups A–D: complete all movements in a round before the automatic rest timer begins. Per-exercise rest and rep-range settings persist in routines and templates.
- Configurable rep ranges and load/assistance steps. Review next-session targets in the workout screen; no suggestion changes targets until Apply selected is pressed. Suggestions use the latest working sets, ignore warm-ups, and avoid load increases after high-RPE or mixed-load sessions. Assisted movements reduce assistance rather than increasing external load.
- Android background/lock-screen rest notifications with countdown, Skip and +30 seconds actions. Native deadlines reconcile into the workout draft when the app resumes. Optional precise-alert access is available under You; without it, Android can defer background alarms. iOS includes actionable active/rest-complete notifications, with device verification still required.
- Interactive 7-day/month/3-month/year charts for strength, volume, consistency and bodyweight. Timed, cardio, assisted and bodyweight exercise histories use duration, distance, assistance and reps respectively. Tap charts to inspect recorded dates; bodyweight/strength charts do not insert fake zero-valued check-ins.
- Saved-workout editing, deletion undo, permanent achievement dates, weekly quests, XP, ranks, and weekly streaks allowing recovery days.
- Hydration, bodyweight check-ins with optional profile update, kg/lb entry/display, and standard kg plate calculator. Every exercise can use Strength, Bodyweight, Assisted, Timed or Cardio logging. Timed holds need a positive duration; cardio needs duration or distance. Assisted sets store assistance separately from added load.
- CSV export includes logging mode, assistance, recorded session bodyweight, duration, distance and supersets. Complete JSON backup/restore also includes templates and progression preferences; older Flutter backups remain supported. Nested routines/drafts/set values are validated before any replacement is saved.

## Existing Android data

The application ID is still `com.example.myroutine`; version 2.2.0 has version code 4. Updating an existing installation requires the same signing certificate. This installable release-mode APK uses this machine's Android debug signing key, as the original development APK does; it is not configured for Play Store publication.

On first Flutter launch, the Android bridge reads `myroutine_database` and relevant SharedPreferences. IDs and links are preserved; workouts, profile, latest weekday routines, favorites, quest rewards/claims, water/bodyweight entries and unfinished drafts are translated into the new SQLite state. The original Room database is left intact. Import failure stops startup instead of silently replacing history. Successful migration is persisted once, and future launches do not re-import.

Flutter does not write new sessions back into the original Java database. Back up in-app before transferring devices. Uninstalling deletes local data; do not uninstall just to bypass a signing mismatch when you need your history.

## Workout screen redesign (2.2.0)

The active logger uses compact set rows with shared column headings, previous-set values where space permits, and a 48-pixel completion target. Completed rows gain a subtle lime highlight. Tap the set number for set type, optional RPE, additional assisted load, or removal with undo. Exercise menus hold logging mode, supersets, rest and progression preferences; the workout menu holds session details and progression review. Numeric values select on tap for quick replacement, and primary editing remains directly in the table. The rest timer is pinned below the scrolling exercise list, with Skip/+30 controls. The Finish action stays in the top bar. Larger text layouts wrap secondary controls rather than overflow.

Validation includes four new widget tests for direct set entry/completion, RPE/type sheets, assisted/cardio/timed modes at 150% text scale, and the pinned rest timer. All 36 Flutter tests pass. No training-data schema changed for this redesign.

The final Android APK was installed over the previous test build; the profile, draft and completed 57 kg × 8 set survived the update. A screenshot of the final sample workout is saved at `artifacts/MyRoutine-Workout-UI-preview.png`. The release-mode APK's signature is verified.

## Build

Verified tooling: Flutter 3.47.7, Dart 3.13.5, Android SDK 37, Android Studio JDK. Dependency versions are locked in `flutter_app/pubspec.lock`.

From `flutter_app` with Flutter available:

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Output: `flutter_app/build/app/outputs/flutter-apk/app-release.apk`. Delivery copy: `artifacts/MyRoutine-Flutter.apk`.

Flutter's native-asset compiler currently fails when its Windows SDK path contains spaces. The workspace build helper runs the local `.tooling/flutter` SDK through a temporary drive alias, checks the source/tests, builds, copies the APK, then removes that alias:

```powershell
.\flutter_app\tools\build-apk.ps1
```

For a system Flutter installation, keep the SDK path free of spaces. Generated Android `local.properties` is machine-specific and regenerated by Flutter.

## Validation and iOS

All 36 Flutter tests pass; the unchanged notification receivers also passed both Android instrumented tests in 2.1.0, and Flutter analysis reports no issues. Tests cover onboarding/navigation, progression and explicit approval, supersets, logging modes, chart aggregation, SQLite persistence, saved-workout editing/calorie recalculation, deletion undo, complete/older/malformed backups, templates, native deadline reconciliation, and legacy data migration. Android emulator checks verified upgrade retention, workout logging and the displayed actionable rest notification; its extension updates the in-app countdown. Native tests verify Skip/Extend receiver persistence and stale-notification rejection. The signed delivery APK is `artifacts/MyRoutine-Flutter-2.2.0.apk` (also copied to `artifacts/MyRoutine-Flutter.apk`).

Run the native action tests with an emulator connected, from `flutter_app/android`: `./gradlew :app:connectedDebugAndroidTest` (Windows: `./gradlew.bat :app:connectedDebugAndroidTest`).

The shared Dart code and iOS project are included. iOS compilation and device verification require macOS/Xcode and plugin tooling. Configure the bundle ID, Apple signing team and distribution credentials there. The Windows build cannot validate Swift/iOS behavior.

## Remaining work

The selected feature additions are implemented. Broader roadmap ideas outside this selection—technique videos, configurable plate inventory, accounts/cloud sync, nutrition, wearables and social challenges—remain future work. Original strength history keeps its recorded load × reps. Explicit Bodyweight/Assisted entries use session bodyweight + extra load − assistance, clamped at zero, for estimated volume; this is a full-bodyweight convention rather than a biomechanical estimate for individual movements. Those estimated loads do not appear as conventional weighted 1RM records. Exercise guidance remains metadata.

Before public release: private release signing, source/dataset licensing, accessibility/large-text/tablet testing, and broader Android/iOS notification checks. Calories and estimated 1RM remain estimates.

## Launcher icon (2.2.1)

Custom lime dumbbell with a purple routine loop on charcoal. Android includes density-specific legacy PNGs, adaptive foreground/background layers, and a monochrome layer for themed icons on Android 13+. iOS AppIcon assets use matching opaque PNGs at every declared size; iOS remains unbuilt on Windows. Editable artwork is `flutter_app/assets/branding/myroutine-icon.svg`; regenerate the platform assets with `flutter_app/tools/generate-icons.ps1` on Windows. The delivery APK is `artifacts/MyRoutine-Flutter-2.2.1.apk`.

## Cardio GPS (2.3.0)

The sixth navigation destination, Cardio, supports Running, Walking, Cycling and Hiking. Users explicitly start a location stream and elapsed-time clock; precise location is required and permission/service errors are shown with settings shortcuts. Android records through geolocator's foreground location service with an ongoing notification and wake lock. iOS includes usage descriptions, location background mode and fitness location settings; Mac compilation and physical-device validation remain outstanding.

Live distance, recording time and average pace (or cycling speed) accompany a locally drawn route trace, without map tiles or an API key. Pause/resume creates separate route segments; poor-accuracy points (>30 m), stationary jitter, stale/out-of-order samples and implausible speeds are filtered. Gaps over 30 seconds are not bridged or added to distance. Missing GPS leaves the recording clock running; average pace/speed includes this recording time. Manual pauses exclude both time and movement. Sessions are limited to 24 hours.

Draft progress is saved every five seconds. If the operating system kills the app, recording stops; reopening recovers the last checkpoint as paused, without counting time while the app was closed. Finish stores GPS metadata and a standard Cardio entry in workout history without replacing an unfinished strength draft. History supports route viewing and delete/undo. Full JSON backups include private route coordinates and a recoverable draft; malformed route data is rejected. Restore is blocked until an existing cardio draft is finished/discarded. CSV includes cardio duration/distance, while the route remains in JSON backups.

All 47 Flutter tests pass and analysis reports no issues. Tests cover distance/filtering, segment boundaries, permission denial, stream failure, pause/resume, recovery, SQLite persistence, backups, rollback, deletion/undo, route layout and large-text layout, alongside the existing suite. Android emulator checks verified precise-location permission, increasing distance from simulated coordinates, continued GPS updates with the screen off, an ongoing location foreground service, saved route details, and preservation of an unfinished strength draft. Release delivery: `artifacts/MyRoutine-Flutter-2.3.0.apk` (also copied to `artifacts/MyRoutine-Flutter.apk`). Real outdoor GPS accuracy and device-specific power management still need physical-device validation.

## Training features (2.4.0)

Timed exercise rows open a hold stopwatch with Start/Pause/Resume/Stop and manual minutes/seconds entry. Stop fills the set duration; the user still checks the set to complete it. Save-and-leave pauses active hold timers, while a normal background/foreground transition keeps the wall-clock stopwatch running. Durations remain stored as seconds for backward compatibility. New templates/repeated sets reset stopwatch state.

Cardio offers optional distance and time goals, visual progress, kilometre splits and partial final laps. Newly recorded GPS points include accumulated distance and active recording time, allowing interpolated kilometre crossings. Older sessions retain their route/totals without invented splits. Goals do not automatically finish recording. Optional device text-to-speech announces every kilometre, every five minutes, and goal achievement; stopping/pausing recording stops speech. Voice availability and media volume depend on the device.

Progress includes longest plank, longest GPS cycling ride, rep records (excluding warm-ups), and fastest rolling 5 km windows from new GPS runs. Workout search in the toolbar matches session/routine names, exercises, notes and dates, with an inclusive date-range filter. You → Training reminders configures one local-time notification per selected weekday. Android uses inexact idle-capable alarms, reschedules on reboot/time-zone/time changes, and requires notification permission; iOS uses recurring calendar notification triggers. Backup/restore includes settings and validates new fields.

Version 2.4.0 included the seven additions above. Street maps were added in 2.4.1 after provider approval. The Android/iOS sources for audio and reminders are included; iOS still requires compilation and device testing on macOS.

Validation for 2.4.0: 57 Flutter tests passed; analysis reported no issues. Four Android device tests passed (weekly reminder calculations/persistence and rest-notification actions). Emulator UI checks verified notification permission, a scheduled reminder alarm, the hold stopwatch filling a measured duration, and saving a completed plank workout. The delivery APK for these seven completed additions is `artifacts/MyRoutine-Flutter-2.4.0.apk`.

## Street maps (2.4.1)

OpenStreetMap street maps are available from active cardio sessions and saved cardio details once GPS points exist. Routes retain segment boundaries, start/end markers and live updates while the map is open. Fit route and Latest point controls adjust the view. Visible linked attribution and a provider privacy note stay below the map. The map requests only visible tiles with an identifying MyRoutine User-Agent; the native cache honors HTTP freshness headers. There is no map prefetch/download feature. GPS recording and the offline route trace do not load tiles. If tiles fail, a message appears and the route overlay remains usable. See `MAP_PROVIDER_PLAN.md` for the approved provider/data flow.

Five additional map tests use local-only tile providers to verify empty routes, no background map loading, segment gaps, controls/attribution, live updates and tile-failure handling without contacting a tile server. All 62 Flutter tests pass; analysis reports no issues. A single Android emulator map viewport successfully loaded online OpenStreetMap tiles with a synthetic route overlay and visible attribution. Android release APK: `artifacts/MyRoutine-Flutter-2.4.1.apk`; its signature was verified. iOS still needs compilation and device verification on a Mac.

## Auto-pause and live cardio (2.5.0)

Auto-pause defaults on and can be switched off in Cardio's Goals & audio cues. About 15 seconds of reliable stationary GPS fixes freezes active time; sustained movement resumes it. GPS stays active during automatic pauses. Manual pause stops GPS and requires explicit resume. Weak or missing GPS is not treated as stationary, and route segments do not bridge pauses. Outdoor validation remains necessary for device-specific behavior.

Android now owns a location foreground-service notification with distance, active elapsed time and average pace (cycling speed for rides). Recording exposes Pause/Finish; automatic pause exposes Resume now/Pause GPS/Finish; manual pause exposes Resume/Finish. Tapping opens Cardio. Notification permission and device lock-screen settings control visibility. Actions reject stale session/state notifications. Drafts checkpoint every five seconds and recover paused after process termination.

iOS includes an embedded CardioLiveActivity WidgetKit target and ActivityKit updates for lock-screen/Dynamic Island metrics on iOS 16.2+. Tapping opens Cardio for controls. Both Runner and extension need signing configuration. This source has not been compiled on macOS or tested on an iPhone.

Validation: all 73 Flutter tests and six Android instrumented tests passed. Tests cover motion/jitter/poor GPS, pause boundaries, checkpoints while paused, storage failure and native notification actions/state guards. Release delivery: artifacts/MyRoutine-Flutter-2.5.0.apk.
