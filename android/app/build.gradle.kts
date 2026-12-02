import java.util.Properties
import java.io.FileInputStream
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "org.lichess.mobileV2"
    // compileSdk = flutter.compileSdkVersion
    // home_widget pulls in glance-appwidget and remote-creation-android, both of which
    // declare in their AAR metadata that all dependents (including the app) must compile
    // against SDK 37+. This cannot be suppressed — it is enforced by AGP at build time.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Flag required by flutter_local_notifications package
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    defaultConfig {
        // Flag required by flutter_local_notifications package
        multiDexEnabled = true
        // Knightly: its own id, so it installs next to the official Lichess app.
        applicationId = "app.knightly"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The scheme of the sign in redirect (kOAuthCustomUriSchemeName in constants.dart).
        manifestPlaceholders["oauthScheme"] = "app.knightly"
        // The name under the icon.
        manifestPlaceholders["appLabel"] = "Knightly"
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = signingConfigs.getByName("release")
        }
        debug {
            applicationIdSuffix = ".debug"
            // Its own sign in redirect, so the release app installed next to it keeps its own.
            manifestPlaceholders["oauthScheme"] = "app.knightly.debug"
        }
    }

    dependenciesInfo {
        includeInApk = false
        includeInBundle = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_11
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Dependency required by flutter_local_notifications package
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.core:core-splashscreen:1.0.1")
}

// Knightly: a profile build (flutter run --profile, to measure) is its own app, `app.knightly.profile`,
// with its own sign in redirect: signed with the debug key, it must never replace the release (Android
// would uninstall the release, and its data, to install it). Set on the app's variant: Flutter copies
// the profile build type to the plugins, which can't have an application id suffix.
androidComponents {
    onVariants(selector().withBuildType("profile")) { variant ->
        variant.applicationId.set("app.knightly.profile")
        variant.manifestPlaceholders.put("oauthScheme", "app.knightly.profile")
        // Its own name, so that it can't be mistaken for the release next to it.
        variant.manifestPlaceholders.put("appLabel", "Knightly Profile")
    }
}
