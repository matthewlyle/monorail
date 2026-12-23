import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

/// The key for the app people are given, kept outside the project. See docs/android.md.
val key = Properties().apply { file(System.getProperty("user.home") + "/.android/tinytunes/signing.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) } }

android {
    namespace = "com.matthewlyle.tinytunes"
    compileSdk = 37
    ndkVersion = "28.2.13676358"

    defaultConfig {
        applicationId = "com.matthewlyle.tinytunes"
        minSdk = 34
        // Android 17 asks everyone for permission to use the home network once an app says it's made for it. See docs/android.md.
        targetSdk = 36
        // Goes up with every commit, so a later build installs over an earlier one.
        versionCode = providers.exec { commandLine("git", "rev-list", "--count", "HEAD") }.standardOutput.asText.get().trim().toInt()
        versionName = "0.1"
        ndk { abiFilters += "arm64-v8a" }
    }

    buildFeatures { compose = true; buildConfig = true }

    signingConfigs { if (!key.isEmpty) create("given") { storeFile = file(key.getProperty("file")); storePassword = key.getProperty("password"); keyAlias = key.getProperty("alias"); keyPassword = key.getProperty("password") } }

    buildTypes {
        // Whether it can be pointed at a pretend server.
        all { buildConfigField("boolean", "CHECKS", "false") }
        debug {
            applicationIdSuffix = ".debug"
            buildConfigField("boolean", "CHECKS", "true")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "rules.pro")
            signingConfig = signingConfigs.findByName("given")
        }
        // As fast as the real one, and it can be pointed at a pretend server.
        create("bench") {
            initWith(getByName("release"))
            signingConfig = signingConfigs.getByName("debug")
            applicationIdSuffix = ".bench"
            matchingFallbacks += "release"
            isProfileable = true
            buildConfigField("boolean", "CHECKS", "true")
        }
    }

    sourceSets.getByName("main").jniLibs.directories.add(layout.buildDirectory.dir("rust").get().asFile.path)
    packaging { resources.excludes += "META-INF/**" }
    lint { checkReleaseBuilds = false }
}

/// The engine, through the small layer in `../native`.
val rust = tasks.register<Exec>("rust") {
    val sdk = androidComponents.sdkComponents.sdkDirectory.get().asFile
    workingDir = file("../native")
    environment("ANDROID_NDK_HOME", "$sdk/ndk/28.2.13676358")
    environment("PATH", System.getProperty("user.home") + "/.cargo/bin:" + System.getenv("PATH"))
    // Leaves this Mac's folders out of the engine.
    val flags = "--remap-path-prefix=${System.getProperty("user.home")}=~"
    environment("RUSTFLAGS", flags); inputs.property("flags", flags)
    commandLine("cargo", "ndk", "-t", "arm64-v8a", "-P", "34", "-o", layout.buildDirectory.dir("rust").get().asFile.path, "build", "--release")
    inputs.files(fileTree("../native") { include("src/**", "Cargo.*") }, fileTree("../../engine") { include("src/**", "Cargo.*") })
    outputs.dir(layout.buildDirectory.dir("rust"))
}
tasks.named("preBuild") { dependsOn(rust) }

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.09.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.animation:animation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.browser:browser:1.10.0")
    implementation("androidx.media3:media3-exoplayer:1.11.2")
    implementation("androidx.media3:media3-session:1.11.2")
    implementation("androidx.profileinstaller:profileinstaller:1.4.1")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-guava:1.11.0")
}
