# Luma TV：Compose 与 Kotlin 的默认规则已由 AGP 提供，这里只保留必要项。
-keep class ai.luma.android.tv.** { *; }

# smbj 走 Java 的 GSS/Kerberos 协商，Android 上没有这些类，只需要让它编译通过。
-dontwarn javax.security.auth.**
-dontwarn javax.el.**
-dontwarn org.ietf.jgss.**
-dontwarn org.slf4j.**
-dontwarn net.engio.mbassy.**

# smbj 与 BouncyCastle 里有反射与 ServiceLoader 入口，整体保留最省心（体积影响很小）。
-keep class com.hierynomus.** { *; }
-keep class net.i2p.crypto.** { *; }
-keep class org.bouncycastle.** { *; }
-dontwarn com.hierynomus.**
-dontwarn net.i2p.crypto.**
-dontwarn org.bouncycastle.**