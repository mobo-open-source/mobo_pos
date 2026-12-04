import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.cybrosys.mobo_pos"
    compileSdk = 36
    ndkVersion = "27.0.12077973"
    buildToolsVersion = "34.0.0"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.cybrosys.mobo_pos"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release signing. Credentials come from android/key.properties (git-ignored)
    // or, for CI, from environment variables, so the build does not depend on
    // one developer's machine. See docs/RELEASE_SIGNING.md.
    //
    // A relative `storeFile` is resolved against the android/ directory.
    val keystoreProperties = Properties()
    val keystorePropertiesFile = rootProject.file("key.properties")
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(keystorePropertiesFile.inputStream())
    }

    fun signingValue(propertyName: String, envName: String): String? =
        keystoreProperties.getProperty(propertyName)?.takeIf { it.isNotBlank() }
            ?: System.getenv(envName)?.takeIf { it.isNotBlank() }

    val releaseStoreFile = signingValue("storeFile", "MOBO_KEYSTORE_PATH")
    val releaseStorePassword = signingValue("storePassword", "MOBO_KEYSTORE_PASSWORD")
    val releaseKeyAlias = signingValue("keyAlias", "MOBO_KEY_ALIAS")
    val releaseKeyPassword = signingValue("keyPassword", "MOBO_KEY_PASSWORD")
    val hasReleaseSigning =
        releaseStoreFile != null &&
            releaseStorePassword != null &&
            releaseKeyAlias != null &&
            releaseKeyPassword != null &&
            rootProject.file(releaseStoreFile).exists()

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(releaseStoreFile!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    // Never produce an unsigned (or debug-signed) release by accident.
    gradle.taskGraph.whenReady {
        val buildsRelease = allTasks.any {
            it.path.startsWith(":app:") &&
                (it.name == "assembleRelease" || it.name == "bundleRelease")
        }
        if (buildsRelease && !hasReleaseSigning) {
            throw GradleException(
                "Release signing is not configured, or the keystore file was not found. " +
                    "Create android/key.properties (see android/key.properties.example) " +
                    "or set MOBO_KEYSTORE_PATH, MOBO_KEYSTORE_PASSWORD, MOBO_KEY_ALIAS and " +
                    "MOBO_KEY_PASSWORD. See docs/RELEASE_SIGNING.md."
            )
        }
    }

    buildTypes {
        release {
            // Sign release with the release keystore (upload key) if available
            if (signingConfigs.names.contains("release")) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
        debug {
            // Keep default debug signing
        }
    }
}

flutter {
    source = "../.."
}
