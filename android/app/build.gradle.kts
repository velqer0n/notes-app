import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing comes from android/key.properties (written by CI from
// repository secrets). Without it the release build is debug-signed.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "app.notty.notty"
    // flutter_local_notifications and androidx.core need API 37 to compile.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Needed by scheduled notifications (reminders) on older Android.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.notty.notty"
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
        if (keyProps.getProperty("storeFile") != null) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    // Native libraries stay uncompressed in the APK (Android's default):
    // update patches between such APKs are ~1.5 MB, between compressed
    // ones several times more. The download is small anyway: the in-app
    // update takes a patch or the gzip copy (tool/make_patches.py).

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
}

// The common APK is for phones: --target-platform drops only Flutter's own
// x86_64 libraries, those of the plugins (40 MB) stay without this.
if (project.hasProperty("phones-only")) {
    androidComponents {
        onVariants { it.packaging.jniLibs.excludes.add("lib/x86_64/**") }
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
    implementation("androidx.appcompat:appcompat:1.7.0")
    // The video editor. The same version as in video_player_android, which
    // brings the player of the same family.
    val media3 = "1.9.2"
    implementation("androidx.media3:media3-common:$media3")
    implementation("androidx.media3:media3-effect:$media3")
    implementation("androidx.media3:media3-transformer:$media3")
    implementation("androidx.media3:media3-exoplayer:$media3")
    // A frame of a video the phone gives none of.
    implementation("androidx.media3:media3-inspector:$media3")
    // Looks into rar, 7z and tar.
    implementation("me.zhanghai.android.libarchive:library:1.1.6")
    // AVIF the phone's own decoder shows green (ten bits a colour).
    implementation("org.aomedia.avif.android:avif:1.3.0.841110fd")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
