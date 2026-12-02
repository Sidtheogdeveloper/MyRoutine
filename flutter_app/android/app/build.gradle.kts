import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val dartDefines = providers.gradleProperty("dart-defines").orNull
    ?.split(',')
    ?.map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    .orEmpty()
val glassPreview = "MYROUTINE_GLASS=true" in dartDefines
val glassUi = "MYROUTINE_GLASS_UI=false" !in dartDefines

android {
    namespace = "com.example.myroutine"
    compileSdk { version = release(37) }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = if (glassPreview) "com.example.myroutine.glass" else "com.example.myroutine"
        manifestPlaceholders["myRoutineAppLabel"] = if (glassPreview) "MyRoutine Glass" else "MyRoutine"
        manifestPlaceholders["myRoutineAuthScheme"] = if (glassPreview) "myroutine-glass" else "myroutine"
        manifestPlaceholders["myRoutineAppIcon"] = if (glassUi) "@drawable/ic_glass_launcher" else "@mipmap/ic_launcher"
        manifestPlaceholders["myRoutineLaunchTheme"] = if (glassUi) "@style/GlassLaunchTheme" else "@style/LaunchTheme"
        manifestPlaceholders["myRoutineNormalTheme"] = if (glassUi) "@style/GlassNormalTheme" else "@style/NormalTheme"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = 37
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (providers.gradleProperty("myroutineCompressNativeLibraries").orNull == "true") {
        packaging.jniLibs.useLegacyPackaging = true
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}
