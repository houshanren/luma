plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "ai.luma.android.tv"
    compileSdk = 35

    defaultConfig {
        applicationId = "ai.luma.android.tv"
        minSdk = 26
        targetSdk = 35
        versionCode = 5
        versionName = "2.5.0"
    }

    buildFeatures {
        compose = true
    }

    buildTypes {
        release {
            // TV 端冷启动敏感：R8 + 资源压缩是基础项，签名沿用 debug 便于本地真机验证。
            isMinifyEnabled = true
            isShrinkResources = true
            // 不用 proguard-android-optimize.txt：R8 的优化阶段会把 TvPlayerSurface 这种
            // 超大 Composable（41 个参数 + 7 组 $changed）的内联与寄存器回收推到极限，
            // 生成的字节码在 Android 9（API 28）的旧校验器上会被拒：
            // VerifyError: register vX has type Reference: DataSource$Factory but expected Boolean，
            // Z9X 每次进电视形态都直接闪退。只裁剪不优化，字节码保持 Kotlin/Compose 原样。
            proguardFiles(
                getDefaultProguardFile("proguard-android.txt"),
                "proguard-rules.pro",
            )
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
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

    // 台标：与手机端同一套（内存 + 磁盘两级缓存），断网也能显示上次拉到的图标。
    implementation("io.coil-kt:coil-compose:2.7.0")

    // 扫码配置：电视上打字太难，二维码让手机打开本地配置页，填完自动回写。
    implementation("com.google.zxing:core:3.5.3")

    // 系统桌面 Play Next 行：把「继续观看 / 下一集」发布给桌面，不在 App 里另存一份。
    implementation("androidx.tvprovider:tvprovider:1.0.0")

    // 播放：与手机端同版本，HLS 直播与 MKV 本地片都走这一套。
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("androidx.media3:media3-datasource:1.5.1")
    // 画质档真进播放器（GL 调色）：RgbAdjustment / HslAdjustment 在这只包里。
    implementation("androidx.media3:media3-effect:1.5.1")

    // SMB：Android 没有系统级 SMB 挂载，用纯 Java 的 smbj 只读浏览 + 本地代理播放。
    // BouncyCastle 由 smbj 自带（bcprov-jdk18on），不要再额外引入 bcprov-jdk15to18，否则资源合并会冲突。
    implementation("com.hierynomus:smbj:0.13.0")
    implementation("org.slf4j:slf4j-android:1.7.36")

    debugImplementation("androidx.compose.ui:ui-tooling")
}