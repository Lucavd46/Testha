import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.unlimited.unlimited"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Rappels locaux programmés (flutter_local_notifications) : désucrage des API Java récentes.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
                applicationId = "app.unlimited.unlimited"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // HTTP en clair : autorisé en debug (serveur local). En release, uniquement si
        // ORG_GRADLE_PROJECT_allowCleartext=true (APK de test). Production : HTTPS obligatoire.
        manifestPlaceholders["usesCleartextTraffic"] = "false"
    }

    // Clé de signature de la bêta : android/key.properties (hors git). Sans ce fichier : clé de debug.
    val keyProps = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.exists()) f.inputStream().use { load(it) }
    }
    signingConfigs {
        if (keyProps.getProperty("storeFile") != null) {
            create("beta") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            manifestPlaceholders["usesCleartextTraffic"] = "true"
        }
        release {
            manifestPlaceholders["usesCleartextTraffic"] =
                (project.findProperty("allowCleartext")?.toString() ?: "false")
            signingConfig = signingConfigs.findByName("beta") ?: signingConfigs.getByName("debug")
        }
    }
}

// Notifications push : ce fichier, propre au projet Firebase, n'est pas versionné. Sans lui, l'app
// se construit et fonctionne normalement ; le réglage « Même quand l'application est fermée » n'apparaît pas.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
