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
    require(parts[1]!! < 100 && parts[2]!! < 100) { "Android minor and patch must fit two digits" }
    val code = parts[0]!! * 100_000_000L +
        parts[1]!! * 1_000_000 +
        parts[2]!! * 10_000 +
        build
    require(code in 1..2_100_000_000L) { "Android version code out of range" }
    return code.toInt()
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

// Only a full build can produce a universal APK. A single-target build must
// never pick up foreign ABIs from plugin AARs or an earlier Rust build.
if (splitPerAbi && requestedAbis.toSet() == setOf("armeabi-v7a", "arm64-v8a", "x86_64")) {
    androidComponents.finalizeDsl { it.splits.abi.isUniversalApk = true }
}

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
            // The engine and privileged classifier both map from the installed APK.
            useLegacyPackaging = false
            // Camera and scanner AARs also ship 32-bit x86. A universal APK
            // must only advertise ABIs with a matching Flutter and Rust runtime.
            excludes += "lib/x86/**"
        }
    }
}

val classifierDir = layout.buildDirectory.dir("generated/arcadia-classifier")
android.sourceSets.getByName("main").jniLibs.srcDir(classifierDir.get().asFile)
val host = when {
    System.getProperty("os.name").startsWith("Windows") -> "windows-x86_64"
    System.getProperty("os.name").startsWith("Mac") -> "darwin-x86_64"
    else -> "linux-x86_64"
}
val compiler = androidComponents.sdkComponents.ndkDirectory.map {
    it.file("toolchains/llvm/prebuilt/$host/bin/clang" + if (host.startsWith("windows")) ".exe" else "")
}
val targets = mapOf("arm64-v8a" to "aarch64-linux-android", "x86_64" to "x86_64-linux-android",
    "armeabi-v7a" to "armv7-linux-androideabi")
for ((abi, target) in targets) {
    val buildClassifier = tasks.register<Exec>("buildArcadiaClassifier_${target.substringBefore('-')}") {
        val source = file("src/main/rust/arcadia_bpf.rs")
        val output = classifierDir.get().file("$abi/libarcadia_bpf.so").asFile
        inputs.file(source)
        inputs.file(rootProject.file("../rust-toolchain.toml"))
        inputs.property("ndk", android.ndkVersion!!)
        outputs.file(output)
        val clangTarget = target.replace("armv7-", "armv7a-")
        executable("rustc")
        args("--edition=2024", "--crate-type=cdylib", "--target=$target", "-Dwarnings",
            "-Cpanic=abort", "-Copt-level=s", "-Clto=fat", "-Cstrip=symbols", "-Clinker=${compiler.get().asFile}",
            "-Clink-arg=--target=$clangTarget${android.defaultConfig.minSdk}",
            "-Clink-arg=-Wl,-soname,libarcadia_bpf.so,-z,max-page-size=16384,-z,common-page-size=16384,-z,relro,-z,now,-z,defs",
            source, "-o", output)
    }
    tasks.named("preBuild").configure { dependsOn(buildClassifier) }
}

flutter {
    source = "../.."
}

kotlin.compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    // mobile_scanner already packages this exact offline decoder. Expose its
    // APIs to the photo worker without adding a second runtime dependency.
    compileOnly("com.google.mlkit:barcode-scanning:17.3.0")
    testImplementation("junit:junit:4.13.2")
}
