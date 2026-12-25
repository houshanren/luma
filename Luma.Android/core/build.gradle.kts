plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    // 契约生成物里的 DTO 带 @Serializable，解析靠 kotlinx.serialization。
    id("org.jetbrains.kotlin.plugin.serialization")
}

android {
    namespace = "ai.luma.android.core"
    compileSdk = 35

    defaultConfig {
        minSdk = 26
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    sourceSets {
        getByName("main") {
            // 契约真源在 Sources/LumaDomain/RemoteContract，生成物直接编进 :core，
            // 不再维护第三份手写 DTO。
            kotlin.srcDir("../../Generated/Contract/kotlin")
        }
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.1")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.8.0")
    // 场景识别：ML Kit 内置标签模型，随包分发、完全端侧跑，不联网也不上传原图。
    implementation("com.google.mlkit:image-labeling:17.0.9")

    // 地区归一 / 能力表是纯 Kotlin，不碰 Android API，直接跑 JVM 单测。
    testImplementation("junit:junit:4.13.2")
}