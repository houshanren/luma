plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "ai.luma.android.mobile"
    compileSdk = 35

    defaultConfig {
        applicationId = "ai.luma.android.mobile"
        minSdk = 26
        targetSdk = 35
        versionCode = 5
        versionName = "2.5.0"
    }

    buildFeatures {
        compose = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // 侧载分发用：与 TV 端一致沿用 debug 签名，保证 assembleRelease 出的包能直接装。
            // 真正上架商店前再换正式 keystore（见 docs/release/distribution.md）。
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    implementation(project(":core"))

    implementation(platform("androidx.compose:compose-bom:2025.04.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    // 列表与生命周期：图库 / 影院的长列表需要 viewModelScope 级别的状态容器。
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    // 封面与缩略图：内存 + 磁盘两级缓存，和 iOS 的 MobileArtworkCache 同一套口径。
    implementation("io.coil-kt:coil-compose:2.7.0")
    // 播放：ExoPlayer 直读 HLS / MP4，替代 iOS 的 AVPlayer。
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("androidx.media3:media3-datasource:1.5.1")
    // 画质档：GL 调色走 media3-effect，只作用于播放画面，不改源。
    implementation("androidx.media3:media3-effect:1.5.1")
    // 前台播放服务：MediaSessionService 负责后台继续播放与系统媒体通知 / 锁屏控制。
    implementation("androidx.media3:media3-session:1.5.1")
    // 锁屏与媒体通知：会话与系统通知已改由 media3-session 提供，此依赖暂时保留兼容。
    implementation("androidx.media:media:1.7.0")
    // 桌面小组件：Glance 用 Compose 语法生成 RemoteViews，对应 iOS 的 WidgetKit 入口。
    implementation("androidx.glance:glance-appwidget:1.1.1")
    debugImplementation("androidx.compose.ui:ui-tooling")
}