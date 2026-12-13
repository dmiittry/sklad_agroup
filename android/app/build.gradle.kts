import java.io.FileInputStream
import java.util.Properties

// Ключ подписи выпуска хранится вне репозитория (решение владельца 13.12.2026): тот же ключ
// компании, что у «Портала» и кассы столовой (~/.agroup-secrets/portal-android.properties).
// Путь можно переопределить через STOREKEEPER_KEY_PROPERTIES.
val releaseKeyFile = file(System.getenv("STOREKEEPER_KEY_PROPERTIES")
    ?: "${System.getProperty("user.home")}/.agroup-secrets/portal-android.properties")
val releaseKey = Properties().apply { if (releaseKeyFile.exists()) load(FileInputStream(releaseKeyFile)) }

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "ru.agroup.agroup_storekeeper"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Отдельный пакет кладовщика: не заменяет водительское приложение.
        applicationId = "ru.agroup.agroup_storekeeper"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKey.isNotEmpty()) {
            create("release") {
                storeFile = file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Без файла ключа — отладочная подпись (такой APK на сайт не выкладывать).
            signingConfig = if (releaseKey.isNotEmpty()) signingConfigs.getByName("release")
                            else signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
