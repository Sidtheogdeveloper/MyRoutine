# Build MyRoutine for iPhone

This is source for MyRoutine 2.4.1, not a compiled IPA. The shared Flutter code has been tested on Windows/Android. The Swift integration, iOS background GPS/audio, training reminders and map attribution link have not yet been compiled or verified with Xcode.

1. On a Mac, install Xcode with its iOS platform tools and Flutter (the project was tested with Flutter 3.47.7 / Dart 3.13.5). Install CocoaPods if requested for native plugin dependencies.
2. In the extracted project directory run `flutter pub get`, `flutter analyze`, and `flutter test`.
3. Open `ios/Runner.xcworkspace` in Xcode. Select Runner, then Signing & Capabilities. Choose your Apple development team, enable automatic signing, and replace `com.example.myroutine` with your registered unique bundle identifier. Configure RunnerTests signing if building tests.
4. Run on an iPhone or simulator and verify workout saving, backup file selection/sharing, and rest notification delivery/actions. All iOS launcher icon sizes are included.
5. For TestFlight/App Store distribution, with Apple Developer Program membership and signing configured, run `flutter build ipa --release`. The IPA is written under `build/ios/ipa/`.
6. For distribution to registered devices, use `flutter build ipa --release --export-method ad-hoc` with an appropriate provisioning profile. The phones must be registered in that profile. A personal Xcode team can be used to run directly on your own device, subject to Apple's limits; that is not a freely distributable IPA.

Do not share signing certificates, private keys, passwords, or provisioning secrets in chat. Configure them on the Mac or through your build provider's secure credential storage.

Official instructions: https://docs.flutter.dev/deployment/ios
