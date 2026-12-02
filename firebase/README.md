# MyRoutine legacy Firebase backend

These functions support earlier releases. The current Flutter app uses Supabase for account authentication, cloud sync, and online coaching. See the [current app setup](../flutter_app/README.md).

## Firebase sync

The following steps apply to Firebase-era clients on project `myroutine-25744`.

1. Register Android with Play Integrity and its APK signing certificate. For APKs distributed exclusively outside Google Play, Firebase recommends requiring device integrity and leaving Play recognition and licensing unchecked. Register iOS separately.
2. Keep Firebase Auth and private Cloud Firestore for workout sync. The sync functions require a billing-enabled Firebase project and are deployed independently with `npx -y firebase-tools@latest deploy --only firestore,functions:syncCatalog,functions:syncRead,functions:syncStage,functions:syncCommit,functions:deleteAccount --project myroutine-25744`.
3. Verify **Sync now** on a physical phone.

## Local emulators

Run Firebase Auth, Functions, and Firestore emulators using a demo project. Pass its demo project ID and emulator host (`10.0.2.2` for Android) with the Firebase build defines. For cloud sync testing against a Firebase project, build in debug mode with `--dart-define=FIREBASE_APP_CHECK_DEBUG=true` and privately register the generated App Check debug token for that test. Keep debug tokens out of source and revoke them after testing.

## Google sign-in

The Android build defaults to the MyRoutine Firebase project's web OAuth client ID. For another Firebase project, enable the Google provider, register the APK signer's SHA-1, and use the web OAuth client ID (client type 3) from the updated Android configuration as `GOOGLE_SERVER_CLIENT_ID` via `--dart-define`. The OAuth client ID is public configuration. Keep OAuth client secrets out of the app. The Android APK must use the registered signing certificate.

For iOS, register the final bundle ID, supply `GOOGLE_IOS_CLIENT_ID` and the same web client ID as Dart defines, and add the reversed iOS client ID as another URL scheme in Runner's Info.plist. Keep the existing MyRoutine URL scheme for Live Activities. Test the signed build on a device.

Existing email users should sign in with email first, then use **Link Google sign-in**. This keeps the same Firebase account and cloud data.
