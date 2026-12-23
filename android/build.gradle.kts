// ai.telenow:sdk — the Android SDK. `example/` is a small app to try it with.
plugins {
    id("com.android.library") version "8.7.3"
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.1.0"
    id("org.jetbrains.kotlin.plugin.compose") version "2.1.0"
    id("maven-publish")
}

group = "ai.telenow"
version = "0.2.0"

android {
    namespace = "ai.telenow.sdk"
    compileSdk = 35
    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    kotlinOptions { jvmTarget = "11" }
    buildFeatures { compose = true }
    testOptions.unitTests {
        isIncludeAndroidResources = true
        // Without it the simulated phone says of every window that the user does not see it.
        all { it.systemProperty("robolectric.areWindowsMarkedVisible", "true") }
    }
    publishing { singleVariant("release") { withSourcesJar() } }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")

    // What an app may have or not. It brings its own, and the SDK looks what is there (`help/Androidx.kt`).
    val maybe = listOf(
        "androidx.compose.ui:ui:1.7.6",
        "androidx.compose.runtime:runtime:1.7.6",
        "androidx.appcompat:appcompat:1.7.0",
        "androidx.core:core:1.13.1",
        "androidx.recyclerview:recyclerview:1.3.2",
    )
    maybe.forEach { compileOnly(it) }
    maybe.forEach { testImplementation(it) }

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("androidx.activity:activity-compose:1.9.3")
    testImplementation("androidx.compose.material3:material3:1.3.1")
    testImplementation("com.google.android.material:material:1.12.0")
}

publishing {
    publications {
        create<MavenPublication>("release") {
            artifactId = "sdk"
            afterEvaluate { from(components["release"]) }
            pom {
                name = "Telenow Android SDK"
                description = "Voice calls with a Telenow agent in an Android app, and the agent's help on the screen."
                url = "https://telenow.ai/docs/sdk-native"
                licenses { license { name = "MIT"; url = "https://opensource.org/license/mit" } }
                developers { developer { name = "Telenow"; url = "https://telenow.ai" } }
                scm { url = "https://github.com/TelenowAI/VOICE_AI_SDKs" }
            }
        }
    }
}
