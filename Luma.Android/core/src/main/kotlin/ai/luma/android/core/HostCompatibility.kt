package ai.luma.android.core

/**
 * 与 Swift 的 `HostProtocolRules.version` 对齐：只有破坏性改动才 +1。
 *
 * 契约生成器只产出 DTO（`Contract/kotlin/LumaContract.kt`），不产出这个常量，
 * 所以两端各存一个数字——升版本时两边一起改，判定逻辑本身只有一份（见下）。
 */
const val LUMA_PROTOCOL_VERSION = 1

/** 协议兼容性：与 Swift 的 `HostCompatibility.Status` 一一对应。 */
enum class HostCompatibility {
    Compatible,

    /** 主机协议更旧：要升级的是那台 Mac。 */
    HostOutdated,

    /** 主机协议更新：要升级的是这台设备。 */
    ClientOutdated,
}

fun HostInfo.compatibility(): HostCompatibility = when {
    protocolVersion == LUMA_PROTOCOL_VERSION -> HostCompatibility.Compatible
    protocolVersion < LUMA_PROTOCOL_VERSION -> HostCompatibility.HostOutdated
    else -> HostCompatibility.ClientOutdated
}

/**
 * 版本对不上时给人看的一句话；对得上返回 null。
 *
 * 文案属于界面外壳，两端各写一份是刻意的（iOS 用 Swift 的文案、Android 用这份），
 * 但「什么时候该提示」只有一处判定。
 */
fun HostInfo.compatibilityMessage(): String? = when (compatibility()) {
    HostCompatibility.Compatible -> null
    HostCompatibility.HostOutdated -> "这台 Mac 上的拾光版本偏旧，更新后再连。"
    HostCompatibility.ClientOutdated -> "设备上的拾光版本偏旧，更新 App 后再连。"
}