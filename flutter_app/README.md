# MyRoutine Flutter

The Android release is **2.15.7**. See the [current features and sync instructions](../README.md#features), [Flutter migration notes](../FLUTTER_MIGRATION.md), and [iOS build guide](BUILD_IOS.md).

## Build and test

```sh
flutter pub get
flutter analyze
flutter test --dart-define=MYROUTINE_COMMUNITY=true
flutter build apk --release --dart-define=MYROUTINE_COMMUNITY=true
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. The production build uses MyRoutine's Supabase project and publishable key by default. Use the existing Android signing configuration when distributing an update to installed copies.

Version 2.10.0 continues to access its backup through Supabase sign-in. Version 2.8.1 uses Firebase sign-in. Linked Firebase users can access their existing backup when the original Firebase UID and verified email match the active Supabase account.

<details>
<summary>Android release history through 2.8.0</summary>

Cardio (2.3.0): a dedicated tab records outdoor running, walking, cycling and hiking with GPS distance, recording time, average pace/speed and an offline route trace. Start requires precise location; Android uses a location foreground service and ongoing notification for screen-off recording. Pause, Finish and Discard stop location updates. Progress is checkpointed every five seconds and recovered as paused after process termination. Routes are stored locally and included in full JSON backups. iOS location configuration is included but requires Mac/device verification.

Training features (2.4.0): hold stopwatch and minutes/seconds entry; optional cardio goals, kilometre splits and device audio cues; personal bests; workout search/date filters; weekly training reminders. Version 2.4.1 adds approved OpenStreetMap street maps for live and saved cardio routes, with attribution, cached tiles, live route updates and an offline route-trace alternative. Map tiles load only when opening the map. See `../MAP_PROVIDER_PLAN.md`. iOS background audio, reminders and map integration require macOS/device verification.

Cardio 2.5.0: automatic motion-based pause/resume, with an optional setting; Android live notification and lock-screen metrics with Pause/Resume/Finish controls. Auto-pause keeps GPS monitoring, while manual pause stops it. iOS includes a wired ActivityKit/WidgetKit extension for live metrics and tap-to-open, pending Mac compilation and device testing.

Version 2.6.0 adds 12 trophies, expanded rank titles, optional Firebase cloud sync, and five internet-only NVIDIA AI tools. Routines and unfinished workouts remain accessible through SQLite. See [Firebase setup](../firebase/README.md) for deployment and validation.

Version 2.7.0 adds a dedicated account screen reachable from onboarding, the app bar, and You. Email sign-up sends a verification link and checks verification when the user returns. The five AI tools now use Google Gemini via Firebase AI Logic. See the Firebase setup guide for Android App Check and the separate cloud-sync deployment.

Version 2.7.1 restores NVIDIA Nemotron for AI and uses Firebase for cloud sync. See the Firebase setup guide for deployment.

Version 2.7.3 uses Google Gemini through Firebase AI Logic for the five AI tools. Cloud sync continues to use the Firebase sync functions, and routines remain available offline.

Version 2.7.4 adds Light, Dark, and System appearance settings and a redesigned account screen with cloud sync status. The AI tools use Gemini 3.5 Flash-Lite through Firebase AI Logic.

Version 2.7.5 runs workout-history questions, weekly reviews, cardio recaps, routine suggestions, and set previews on the device. It recognizes workout-specific phrases and asks for clarification for unsupported requests.

Version 2.8.0 keeps Firebase email and Google sign-in and stores synced records in Supabase. On the phone with your data, open **Account → Cloud sync** and tap **Sync this phone** or **Sync now**. Wait for **Up to date**, then sign in with the same verified account on another device. A fresh installation restores automatically. A device with existing local records asks you to enable sync first. Routines and saved sessions remain available offline, and unfinished workouts stay on the device.

</details>

## Build against a separate Supabase project

Apply the [Supabase migrations](../supabase/migrations) to the test project, enable Supabase Auth, and allow the mobile callback `myroutine://auth/callback`. Use that project's URL and publishable key in the build.

For workout sync, use the test token's `iss` value in a test-only copy of the native-auth and legacy-compatibility sync migrations. For Google sign-in, configure the provider on the test project and use `GOOGLE_SERVER_CLIENT_ID` and, on iOS, `GOOGLE_IOS_CLIENT_ID`.

```sh
flutter build apk --release --dart-define=MYROUTINE_COMMUNITY=true --dart-define=SUPABASE_URL=<pilot-url> --dart-define=SUPABASE_PUBLISHABLE_KEY=<pilot-key>
```

Provision reviewer accounts in `community.reviewers` using verified Supabase Auth user IDs. Reviewers verify gym ownership and resolve community reports under **Community → My Gym → Review dashboard**. The [database tests](../supabase/tests) cover gym access, shared templates, ranked discovery, and backup compatibility.
## Dark Glass Android edition

The standard **MyRoutine** Android build uses the charcoal and lavender interface. To build the prior visual style on the main app package, add `--dart-define=MYROUTINE_GLASS_UI=false`.

Add `--dart-define=MYROUTINE_GLASS=true` only when building the separate **MyRoutine Glass** preview. That preview has its own Android package and local data.

Glass uses `myroutine-glass://auth/callback`. Register that callback with Supabase before relying on email links that open the Glass app. Native Google sign-in and Firebase phone alerts require separate registration for the Glass Android package.
