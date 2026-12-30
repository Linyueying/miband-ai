import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 独立签名配置：优先读 app/android/bandai-keystore.properties（已 gitignore）。
// 可运行仓库根目录 tools/gen-signing-key.sh 一键生成两端同源证书。
val keystorePropsFile = rootProject.file("bandai-keystore.properties")
val keystoreProps = Properties().apply {
    if (keystorePropsFile.exists()) {
        keystorePropsFile.inputStream().use { load(it) }
    }
}
val keystoreStoreFile = keystoreProps.getProperty("storeFile")
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?.let { path ->
        val f = file(path)
        if (f.isAbsolute) f else rootProject.file(path)
    }
val hasReleaseSigning = keystoreStoreFile != null
    && keystoreStoreFile.exists()
    && !keystoreProps.getProperty("password").isNullOrEmpty()
    && !keystoreProps.getProperty("alias").isNullOrEmpty()

android {
    namespace = "com.yueying.bandai_clean"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 必须与 watch/src/manifest.json 的 package 完全一致，
        // 否则小米穿戴 interconnect 通道无法匹配两端应用。
        applicationId = "com.yueying.mibandai"
        minSdk = 26
        targetSdk = 33
        versionCode = 119
        versionName = "0.1.22"
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = keystoreStoreFile
                storePassword = keystoreProps.getProperty("password")
                keyAlias = keystoreProps.getProperty("alias")
                keyPassword = keystoreProps.getProperty("keyPassword")
                    ?.takeIf { it.isNotEmpty() }
                    ?: keystoreProps.getProperty("password")
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            isShrinkResources = false
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        debug {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

dependencies {
    // 小米官方公开分发的穿戴第三方通信 SDK（由 tools/fetch-xms-sdk.sh 下载到 libs/）
    implementation(files("libs/xms-wearable-lib_1.4_release.aar"))
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
