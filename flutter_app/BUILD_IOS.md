# Build MyRoutine for iPhone

MyRoutine 2.12.0 ships as Flutter source for iOS. The Swift integration, background GPS and audio, reminders, and strength and cardio Live Activities require Xcode and device verification.

1. On a Mac, install Xcode with its iOS platform tools and Flutter (the project was tested with Flutter 3.47.7 / Dart 3.13.5). Install CocoaPods if requested for native plugin dependencies.
2. In the extracted project directory run `flutter pub get`, `flutter analyze`, and `flutter test`.
3. Open `ios/Runner.xcworkspace` in Xcode. Select Runner, then Signing & Capabilities. Choose your Apple development team, enable automatic signing, and replace `com.example.myroutine` with your registered unique bundle identifier. Also select the CardioLiveActivity target, choose the same signing team, and change its bundle identifier to your app identifier followed by .CardioLiveActivity. Configure RunnerTests signing if building tests.
4. The included widget extension supports Live Activities on iOS 16.2 or later. Test Lock Screen and Dynamic Island metrics for strength and cardio, and tap each activity to open MyRoutine. Verify auto-pause, background GPS, workout saving, backup file sharing, and rest alerts on a device.
5. For TestFlight or App Store distribution, with Apple Developer Program membership and signing configured, run `flutter build ipa --release --dart-define=MYROUTINE_COMMUNITY=true`. The IPA is written under `build/ios/ipa/`.
6. For distribution to registered devices, use `flutter build ipa --release --export-method ad-hoc` with an appropriate provisioning profile. The phones must be registered in that profile. A personal Xcode team can be used to run directly on your own device, subject to Apple's limits; that is not a freely distributable IPA.

Do not share signing certificates, private keys, passwords, or provisioning secrets in chat. Configure them on the Mac or through your build provider's secure credential storage.

Official instructions: https://docs.flutter.dev/deployment/ios

For account and cloud sync setup, see the [Supabase instructions](README.md#build-against-a-separate-supabase-project). Configure Google sign-in for the signed iOS bundle and pass its client ID as `GOOGLE_IOS_CLIENT_ID`. Verify account access, offline routines, the workout assistant, and dictation on a physical iPhone.
