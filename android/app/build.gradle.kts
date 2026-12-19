plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

fun androidVersionCode(versionName: String?, buildNumber: Int?): Int {
    val parts = versionName
        ?.split('.')
        ?.map { it.toIntOrNull() }
        ?: emptyList()
    require(parts.size == 3 && parts.all { it != null && it >= 0 }) {
        "pubspec version '$versionName' is not a MAJOR.MINOR.PATCH version, " +
            "so no stable Android version code can be derived from it"
    }
    val build = buildNumber ?: 1
    require(build in 0..9_999) {
        "build number $build does not fit the version-code layout (0..9999)"
    }
    return parts[0]!! * 100_000_000 +
        parts[1]!! * 1_000_000 +
        parts[2]!! * 10_000 +
        build
}

val releaseSigningValues = mapOf(
    "ARCADIAPLUS_KEYSTORE_PATH" to System.getenv("ARCADIAPLUS_KEYSTORE_PATH"),
    "ARCADIAPLUS_KEYSTORE_PASSWORD" to System.getenv("ARCADIAPLUS_KEYSTORE_PASSWORD"),
    "ARCADIAPLUS_KEY_ALIAS" to System.getenv("ARCADIAPLUS_KEY_ALIAS"),
    "ARCADIAPLUS_KEY_PASSWORD" to System.getenv("ARCADIAPLUS_KEY_PASSWORD"),
)
val hasAnyReleaseSigningValue = releaseSigningValues.values.any { !it.isNullOrBlank() }
val hasCompleteReleaseSigningConfig = releaseSigningValues.values.all { !it.isNullOrBlank() }
require(!hasAnyReleaseSigningValue || hasCompleteReleaseSigningConfig) {
    "Release signing requires all ARCADIAPLUS_KEYSTORE_* environment variables"
}

val requestedAbis = providers.gradleProperty("target-platform").orNull
    ?.split(',')?.map { platform ->
        when (platform.trim()) {
            "android-arm" -> "armeabi-v7a"
            "android-arm64" -> "arm64-v8a"
            "android-x64" -> "x86_64"
            else -> error("Unsupported Android target platform: $platform")
        }
    }.orEmpty()
val splitPerAbi = providers.gradleProperty("split-per-abi").orNull.toBoolean()

android {
    namespace = "com.blueokanna.arcadiaplus"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.blueokanna.arcadiaplus"
        if (providers.gradleProperty("target").orNull?.replace('\\', '/')
                ?.endsWith("scripts/verify_memory_budget.dart") == true) {
            applicationIdSuffix = ".memorybench"
        }
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = androidVersionCode(flutter.versionName, flutter.versionCode)
        versionName = flutter.versionName
        
        // Plugins can include libraries for ABIs that this Flutter build did
        // not produce. Do not advertise those ABIs in a single-target APK.
        // Split builds already apply their own filters and must keep control.
        if (requestedAbis.isNotEmpty() && !splitPerAbi) {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(requestedAbis)
            }
        }
    }

    signingConfigs {
        if (hasCompleteReleaseSigningConfig) {
            create("release") {
                storeFile = file(releaseSigningValues.getValue("ARCADIAPLUS_KEYSTORE_PATH")!!)
                storePassword = releaseSigningValues.getValue("ARCADIAPLUS_KEYSTORE_PASSWORD")
                keyAlias = releaseSigningValues.getValue("ARCADIAPLUS_KEY_ALIAS")
                keyPassword = releaseSigningValues.getValue("ARCADIAPLUS_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasCompleteReleaseSigningConfig) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
                }
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }

    // AssetManager can map fonts and GeoIP directly from the APK. Inflating
    // the bundled CJK font alone otherwise allocates another 17 MiB at startup.
    androidResources {
        noCompress += listOf("ttf", "otf", "mmdb")
    }
    
    packaging {
        jniLibs {
            // AGP >= 8.5.1 aligns uncompressed native libraries to 16 KiB.
            // Keep APK and Play-generated APKs on the same mmap loading path.
            useLegacyPackaging = false
        }
    }
}

flutter {
    source = "../.."
}

kotlin.compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    testImplementation("junit:junit:4.13.2")
}
