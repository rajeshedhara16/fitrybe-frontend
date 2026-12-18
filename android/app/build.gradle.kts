import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase, for push notifications.
//
// The Google Services plugin fails the build outright when google-services.json
// is missing, which would mean nobody could build Fitrybe without first being
// handed Firebase credentials. Applied conditionally instead: with the file in
// place push works, and without it the app builds and runs exactly as it did
// before push existed, with PushService quietly inert.
val googleServicesConfig = file("google-services.json")
if (googleServicesConfig.exists()) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.lifecycle(
        "google-services.json not found in android/app — building without push " +
            "notifications. See PUSH_NOTIFICATIONS.md to set it up."
    )
}

// Release signing.
//
// The upload key's location and passwords live in android/key.properties,
// which is git-ignored along with *.jks, so nothing secret is ever committed.
// See android/key.properties.example for the format and how to make the key.
// Without the file a release build is signed with the debug key so that
// `flutter run --release` still works on a dev machine, but Google Play
// refuses anything signed that way, and the build says so.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.fitrybe.fitrybe"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by flutter_local_notifications, which draws the
        // notifications push arrives as: it uses java.time, and without this
        // the build fails at checkDebugAarMetadata rather than at runtime.
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.fitrybe.fitrybe"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                fun required(key: String): String =
                    keystoreProperties.getProperty(key)?.takeIf { it.isNotBlank() }
                        ?: throw GradleException("android/key.properties is missing \"$key\".")

                // Relative paths are read from the android/ folder; an
                // absolute path keeps the key outside the project entirely.
                storeFile = rootProject.file(required("storeFile"))
                storePassword = required("storePassword")
                keyAlias = required("keyAlias")
                keyPassword = required("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "android/key.properties not found: this release build is signed " +
                        "with the DEBUG key and Google Play will reject it. " +
                        "See android/key.properties.example."
                )
                signingConfigs.getByName("debug")
            }
        }
    }
}

dependencies {
    // Backs the desugaring switched on above, supplying java.time and friends
    // on older Android versions.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

flutter {
    source = "../.."
}
