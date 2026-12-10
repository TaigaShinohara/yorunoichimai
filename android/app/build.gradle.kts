import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 署名はプロジェクト専用キーストア（.local/ 配下、VM交換でも残る場所）を使う。
// 既定デバッグ鍵は使わない（鍵が変わると上書きインストールできずデータが消えるため）。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("../.local/key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.taigashinohara.yorunoichimai"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        create("yorunoichimai") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { rootProject.file(it as String) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    defaultConfig {
        applicationId = "com.taigashinohara.yorunoichimai"
        // 端末AI（ML Kit GenAI Prompt API）の要件として 26 以上を明示する。
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.getByName("yorunoichimai")
        }
        release {
            signingConfig = signingConfigs.getByName("yorunoichimai")
            // ★端末AI必須設定：R8 が ML Kit GenAI のクラスを変換すると
            // AICore 連携が壊れ、実機で生成だけが失敗する（デバッグでは再現しない）。
            // ガイド「端末AI組み込みガイド」の Step 2 に従い明示的に切る。
            isMinifyEnabled = false
            isShrinkResources = false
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
