pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "LumaAndroid"

// :core 只放契约、网络与令牌存储；两个 App 模块各自写自己的界面，不共享布局。
include(":core")
include(":mobile")
include(":tv")