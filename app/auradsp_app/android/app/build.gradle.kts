plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.auradsp.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 包名 [用户裁定 2026-12-03]：com.auradsp.app（原 com.auradsp.auradsp_app）。
        // 变更后旧包名不会自动升级，测试机需先卸载旧版。
        applicationId = "com.auradsp.app"
        // Android 8.0 (API 26) 基线，对齐 engine CMake -DANDROID_PLATFORM=android-26。
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }

        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_STL=c++_static",
                    "-DAURADSP_ENABLE_PLUGINS=OFF",
                    "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON",
                )
                targets += listOf("auradsp_engine", "auradsp_audio")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("../../../../core/android/engine/CMakeLists.txt")
        }
    }

    packaging {
        jniLibs {
            // 不压缩打包 .so 以保持 APK ZIP 内的 16KB 页对齐（Android 15+ 强要求）。
            useLegacyPackaging = false
        }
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

dependencies {
    // Shizuku（B5b）：Rootless Shizuku 模式的权限与 shell 通道。
    // provider 负责 binder 分发（Manifest 里的 ShizukuProvider），api 提供 ping/授权/newProcess。
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
}

flutter {
    source = "../.."
}
