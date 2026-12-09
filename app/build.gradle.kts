plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// -PidSuffix=a  →  installs side by side as app.fliphoto.a (used by per-task lab builds)
val idSuffix: String? = (project.findProperty("idSuffix") as String?)?.takeIf { it.isNotBlank() }

android {
    namespace = "app.fliphoto"
    compileSdk = 35

    defaultConfig {
        applicationId = "app.fliphoto"
        // The local Apple Silicon emulator also uses arm64-v8a.
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }
        minSdk = 30
        targetSdk = 35
        versionCode = 900
        versionName = "0.9.0"
        manifestPlaceholders["appLabel"] = if (idSuffix != null) "fp·$idSuffix" else "@string/app_name"
        // Logs tap-to-motion times of the transitions (tag FpPerf). Off in release.
        buildConfigField("boolean", "PERF_TRACE", "false")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    androidResources {
        noCompress += listOf("tflite", "wav")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildTypes {
        debug {
            isMinifyEnabled = false
            if (idSuffix != null) applicationIdSuffix = ".$idSuffix"
            buildConfigField("boolean", "PERF_TRACE", "true")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        // Release code (R8, not debuggable) signed with this machine's debug key, so it installs
        // over a debug build for measuring: `FP_VARIANT=perf scripts/dev/fp build <dir>`.
        create("perf") {
            initWith(getByName("release"))
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
            buildConfigField("boolean", "PERF_TRACE", "true")
        }
    }

    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
        jniLibs {
            useLegacyPackaging = false
        }
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.02.00"))

    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.10.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.graphics:graphics-path:1.0.1")

    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")

    implementation("androidx.exifinterface:exifinterface:1.3.7")

    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("io.coil-kt:coil-video:2.7.0")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("com.google.ai.edge.litert:litert:1.2.0")

    // The pinned Gradle distribution also provides these jars for offline unit test runs.
    val gradleLib = gradle.gradleHomeDir?.resolve("lib")
    val bundledJunit = gradleLib?.resolve("junit-4.13.2.jar")
    val bundledHamcrest = gradleLib?.resolve("hamcrest-core-1.3.jar")
    if (bundledJunit?.isFile == true && bundledHamcrest?.isFile == true) {
        testImplementation(files(bundledJunit, bundledHamcrest))
    } else {
        testImplementation("junit:junit:4.13.2")
    }
}
