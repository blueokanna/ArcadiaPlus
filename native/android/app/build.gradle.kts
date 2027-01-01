import org.gradle.api.file.ConfigurableFileCollection
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.FileSystemOperations
import org.gradle.api.provider.ListProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFiles
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction
import org.gradle.process.ExecOperations
import javax.inject.Inject

plugins {
    id("com.android.application") version "9.5.3"
}

val supportedAbis = setOf("arm64-v8a", "armeabi-v7a", "x86_64")
val nativeAbis = providers.gradleProperty("arcadiaAbis")
    .map { value -> value.split(',').map(String::trim).distinct().also { list ->
        require(list.isNotEmpty() && list.all(supportedAbis::contains)) { "Invalid arcadiaAbis: $value" }
    } }
    .orElse(supportedAbis.toList())

val profileOverride = providers.gradleProperty("arcadiaRustProfile").map { value ->
    require(value in setOf("debug", "release")) { "Invalid arcadiaRustProfile: $value" }
    value
}

android {
    namespace = "com.blueokanna.arcadiapro"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    defaultConfig {
        applicationId = "com.blueokanna.arcadiaplus.future"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        ndk.abiFilters.addAll(nativeAbis.get())
    }

    packaging.jniLibs.useLegacyPackaging = false
    buildTypes {
        getByName("debug") {
            applicationIdSuffix = providers.gradleProperty("arcadiaDebugSuffix").orElse(".debug").get()
        }
    }
}

dependencies {
    implementation("androidx.activity:activity:1.11.0")
}

abstract class CompileArcadiaRust @Inject constructor(
    private val execOperations: ExecOperations,
    private val fileSystemOperations: FileSystemOperations,
) : DefaultTask() {
    @get:Input abstract val abis: ListProperty<String>
    @get:Input abstract val rustProfile: Property<String>
    @get:Input abstract val apiLevel: Property<Int>
    @get:Input abstract val ndkRevision: Property<String>
    @get:InputFiles @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val sources: ConfigurableFileCollection
    @get:Internal abstract val crateDirectory: DirectoryProperty
    @get:Internal abstract val ndkDirectory: DirectoryProperty
    @get:OutputDirectory abstract val jniLibraries: DirectoryProperty

    @TaskAction
    fun compile() {
        val crate = crateDirectory.get().asFile
        val output = jniLibraries.get().asFile
        val buildDirectory = crate.resolve("target/android")
        val targets = abis.get().flatMap { abi -> listOf("-t", abi) }
        val profile = rustProfile.get()
        val flags = if (profile == "release") listOf("--release") else emptyList()
        execOperations.exec {
            workingDir(crate)
            environment("ANDROID_NDK_HOME", ndkDirectory.get().asFile)
            environment("CARGO_TARGET_DIR", buildDirectory)
            commandLine(listOf("cargo", "ndk", "--platform", apiLevel.get().toString()) +
                targets + listOf("rustc", "--locked", "--lib", "--crate-type", "cdylib") + flags)
        }.assertNormalExitValue()
        // The application's cdylib already links Corduit via the core rlib.
        // Keep the compatibility cdylib emitted by Cargo out of the APK.
        val libraries = abis.get().associateWith { abi ->
            val target = when (abi) {
                "arm64-v8a" -> "aarch64-linux-android"
                "armeabi-v7a" -> "armv7-linux-androideabi"
                "x86_64" -> "x86_64-linux-android"
                else -> error("Unsupported ABI $abi")
            }
            buildDirectory.resolve("$target/$profile/libarcadia_native.so").also { check(it.isFile) }
        }
        fileSystemOperations.sync {
            into(output)
            libraries.forEach { (abi, library) -> from(library) { into(abi) } }
        }
    }
}

val crate = layout.projectDirectory.dir("../..")
val repository = crate.dir("..")
androidComponents.onVariants { variant ->
    val task = tasks.register<CompileArcadiaRust>("compile${variant.name.replaceFirstChar(Char::uppercaseChar)}ArcadiaRust") {
        abis.set(nativeAbis)
        rustProfile.set(profileOverride.orElse(if (variant.buildType == "release") "release" else "debug"))
        apiLevel.set(variant.minSdk.apiLevel)
        ndkRevision.set(android.ndkVersion!!)
        ndkDirectory.set(androidComponents.sdkComponents.ndkDirectory)
        crateDirectory.set(crate)
        sources.from(fileTree(crate) { include("Cargo.toml", "Cargo.lock", "build.rs", "src/**") })
        sources.from(fileTree(repository) { include("rust-toolchain.toml", ".cargo/config.toml", "rust/Cargo.toml", "rust/build.rs", "rust/src/**", "assets/fonts/*.ttf", "assets/service_marks/*.png", "assets/Country.mmdb") })
        jniLibraries.set(layout.buildDirectory.dir("generated/arcadia/${variant.name}/jniLibs"))
    }
    variant.sources.jniLibs?.addGeneratedSourceDirectory(task, CompileArcadiaRust::jniLibraries)
}
