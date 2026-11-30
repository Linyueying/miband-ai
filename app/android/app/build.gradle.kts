import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 复用 BandAI 那套证书：小米穿戴要求手机 APK 与手表 rpk 证书一致，
// 我们的 rpk 就是用它签的（SHA-256 94d36e15…）。
val keystoreProps = Properties().apply {
    val f = file("/opt/bandai-dev/apk/keystore/keystore-password.txt")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "com.yueying.bandai_clean"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 必须和手表 rpk 的 package 完全一致：小米穿戴用「包名+证书」认这个手表应用，
        // 换个包名 launchWearApp 直接 AppNotInstalledException（探针实测）。
        applicationId = "com.zpt.studio.bandai"
        // XMS 要求 API 26+；bandai 宿主也是 26
        minSdk = 26
        targetSdk = 33
        // 覆盖安装老注入版（versionCode 46）要更大
        versionCode = 113
        versionName = "3.2.2"
    }

    signingConfigs {
        create("bandai") {
            storeFile = file("/opt/bandai-dev/apk/keystore/bandai-test.keystore")
            storePassword = keystoreProps.getProperty("password")
            keyAlias = keystoreProps.getProperty("alias")
            keyPassword = keystoreProps.getProperty("password")
        }
    }

    buildTypes {
        release {
            // 混淆会把类名改掉，方舟/壳子都靠反射找类，这里一律关掉
            isMinifyEnabled = false
            isShrinkResources = false
            signingConfig = signingConfigs.getByName("bandai")
        }
        debug {
            signingConfig = signingConfigs.getByName("bandai")
        }
    }
}

dependencies {
    // 从原版 APK 的 dex 里抽出来的整包运行时（小米穿戴 SDK + 它依赖的 R8 重命名库，
    // 去掉了 com.sarmon 的应用层类）。z1.i 这类类会 new androidx.navigation.c／d.n，
    // 只抽 com.xiaomi 会 NoClassDefFound，所以整包带上。
    implementation(files("libs/bandai-sdk.jar"))
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
