import java.util.Base64
import java.util.Properties
import java.security.MessageDigest
import groovy.json.JsonSlurper

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Flutter forwards dart-defines as a Gradle input, including when it reuses a
// daemon. Derive the sandbox identity from the same flag the test asserts.
val benchmarkDefines = (project.findProperty("dart-defines") as? String).orEmpty()
    .split(',').filter { it.isNotBlank() }.mapNotNull {
        runCatching { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }.getOrNull()
    }
val benchmarkBuild = benchmarkDefines.contains("MESTING_ISOLATED_BENCHMARK=true")

android {
    namespace = "com.mesting.music"
    compileSdk = flutter.compileSdkVersion
    // integration_test currently requires this newer NDK. Pinning it here
    // keeps local and CI Release builds on the same compatible toolchain.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    // Renderer recovery follows the native flavor, not the public package ID.
    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "com.mesting.music"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Only a Xiaomi-issued App ID can enable the official focus route.
        resValue("string", "mesting_hyperos_island_app_id",
            providers.gradleProperty("mestingHyperOsIslandAppId").orElse("").get())
        externalNativeBuild {
            cmake {
                arguments += "-DANDROID_STL=c++_static"
            }
        }
        // Explicit, profile-only sandbox. Release entry points cannot inherit
        // a benchmark identity or renderer override from a forgotten env var.
        val sandbox = benchmarkBuild
        // Static shortcuts must target the actual installed package, including
        // isolated profile builds that intentionally use a different identity.
        resValue("string", "mesting_shortcut_package", if (sandbox)
            "com.mesting.music.beta.benchmark" else "com.mesting.music")
        if (sandbox && gradle.startParameter.taskNames.none { it.contains("Profile", ignoreCase = true) }) {
            throw GradleException("mestingBenchmark is allowed only for profile builds")
        }
        resValue("string", "mesting_benchmark_backend", if (sandbox)
            benchmarkDefines.firstOrNull { it.startsWith("MESTING_BENCHMARK_BACKEND=") }
                ?.substringAfter('=') ?: "auto" else "auto")
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    flavorDimensions += "distribution"
    productFlavors {
        create("stable") {
            dimension = "distribution"
        }
        // The flavor still selects the existing UI/native libraries. From
        // 1.0.50 daily releases use the requested public package identity;
        // only isolated profile benchmarks retain their separate sandbox.
        create("beta") {
            dimension = "distribution"
            applicationIdSuffix = if (benchmarkBuild)
                ".beta.benchmark" else ""
        }
    }

    buildTypes {
        release {
            // Public builds carry only the 64-bit ARM engine and native code.
            ndk.abiFilters.clear()
            ndk.abiFilters.add("arm64-v8a")
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

android.sourceSets.getByName("beta").jniLibs.srcDir("../../third_party/ffmpeg/android-jni")
android.sourceSets.getByName("beta").assets.srcDir("../../third_party/ffmpeg/android-assets")
android.sourceSets.getByName("main").jniLibs.srcDir("../../third_party/zego_liveroom/jni")
android.sourceSets.getByName("main").jniLibs.srcDir("../../third_party/kugou_effect_runtime/jni")

androidComponents {
    onVariants(selector().withFlavor("distribution" to "beta")) { variant ->
        // The AV3A tools run from the read-only installed native library path.
        variant.packaging.jniLibs.useLegacyPackaging.set(true)
    }
    onVariants(selector().withBuildType("release")) { variant ->
        // Guard against bundled vendor SDK libraries for unsupported ABIs.
        variant.packaging.jniLibs.excludes.add("lib/armeabi-v7a/**")
        variant.packaging.jniLibs.excludes.add("lib/x86/**")
        variant.packaging.jniLibs.excludes.add("lib/x86_64/**")
    }
}

flutter {
    source = "../.."
}

// The upstream 3.41.9 Release engine ignores explicit OpenGLES selection. Use
// our pinned, narrowly patched native libraries only in betaRelease. Keeping
// the official Java embedding preserves plugin compatibility, and other
// flavors/build modes keep their existing upstream engine dependencies.
val recoveryEngineDirectory = rootProject.file("../third_party/flutter_engine/android-release")
val recoveryEngineJar = recoveryEngineDirectory.resolve("arm64-v8a-release.jar")
android.sourceSets.maybeCreate("betaRelease").assets.srcDir(recoveryEngineDirectory.resolve("assets"))
// Browser security assets are local and pinned; no signature proxy or server.
// Native assets are separate from Flutter's public media/catalog bundle.
android.sourceSets.getByName("main").assets.srcDir(rootProject.file("../third_party/qishui_web_auth/android-assets"))
configurations.configureEach {
    if (name.startsWith("betaRelease")) {
        exclude(group = "io.flutter", module = "arm64_v8a_release")
        exclude(group = "io.flutter", module = "armeabi_v7a_release")
        // Keep only the pinned ARM64 recovery engine in public beta releases.
        exclude(group = "io.flutter", module = "x86_64_release")
    }
}
dependencies {
    implementation(files("../../third_party/zego_liveroom/ZegoLiveRoom.jar"))
    // Pinned system transport; fast IPv4/IPv6 connection fallback precedes
    // dispatch. Replay policy is enforced by MusicHttpExchange.
    implementation("com.squareup.okhttp3:okhttp:5.3.2")
    add("betaReleaseImplementation", files(recoveryEngineJar))
    // audio_service already supplies media 1.7.0 at runtime through its
    // implementation dependency. Our narrow foreground bridge also needs the
    // superclass and MediaStyle on the app's compile classpath; do not add a
    // second runtime library or upgrade the pinned playback dependency.
    compileOnly("androidx.media:media:1.7.0")
    // webview_flutter_android already packages this version. The lyric-stage
    // startup bridge needs the same API on the application's compile classpath.
    compileOnly("androidx.webkit:webkit:1.15.0")
}
tasks.withType<JavaCompile>().configureEach {
    // The existing music notification's room text is stored as UTF-8 source,
    // independent of the Windows build machine's default code page.
    options.encoding = "UTF-8"
}
val verifyRecoveryEngine = tasks.register("verifyMestingReleaseEngine") {
    // Execute on each release build so a stale SDK, missing binary or changed
    // file fails before packaging rather than silently restoring Vulkan.
    doLast {
        val manifestFile = recoveryEngineDirectory.resolve("engine-manifest.json")
        check(manifestFile.isFile) { "Build/export the pinned Release engine first; see third_party/flutter_engine/README.md" }
        val manifest = JsonSlurper().parse(manifestFile) as Map<*, *>
        val expectedRevision = "42d3d75a56efe1a2e9902f52dc8006099c45d937"
        check(manifest["runtimeMode"] == "release" && manifest["upstreamEngineRevision"] == expectedRevision)
        val properties = Properties().apply {
            rootProject.file("local.properties").inputStream().use { load(it) }
        }
        val sdkStamp = file("${properties.getProperty("flutter.sdk")}/bin/cache/engine.stamp")
        check(sdkStamp.readText().trim() == expectedRevision) { "Flutter SDK differs from the pinned native Release engine" }
        fun digest(file: java.io.File) = MessageDigest.getInstance("SHA-256")
            .digest(file.readBytes()).joinToString("") { "%02x".format(it) }
        val patch = rootProject.file("../third_party/flutter_engine/release-opengles.patch")
        check(digest(patch) == manifest["patchSha256"]) { "Rebuild the engine after changing its patch" }
        val entries = manifest["files"] as List<*>
        val engine = entries.filterIsInstance<Map<*, *>>()
            .singleOrNull { it["jar"] == recoveryEngineJar.name }
        check(engine != null && recoveryEngineJar.isFile &&
            digest(recoveryEngineJar) == engine["jarSha256"]) {
            "Release engine missing or checksum mismatch: ${recoveryEngineJar.name}"
        }
        val license = recoveryEngineDirectory.resolve("assets/LICENSE.flutter-engine.txt")
        check(license.isFile && digest(license) == manifest["licensesSha256"]) { "Keep the complete engine license payload" }
    }
}
tasks.matching { it.name == "preBetaReleaseBuild" }.configureEach {
    dependsOn(verifyRecoveryEngine)
}
