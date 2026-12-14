#!/bin/sh
set -eu
cd "$(dirname "$0")"

# 文档口径 lint：发布前先确认对外文案已切到 11 个基础能力 + 41 个动作。
./Tools/dev/doc_lint.sh

# MARK: - 签名（preview 与完整构建共用）
#
# 固定的本地开发签名身份：ad-hoc 签名的身份等于二进制哈希，每次重编译都会变，
# 钥匙串会把新包当成另一个 App 反复要求授权；用一张一次生成的自签名证书签名，
# 钥匙串的「始终允许」才能长期有效。preview 也必须走这里：只替换二进制会让包
# 回到 ad-hoc 身份，登录 Cookie / 网盘凭据就会在保存时反复弹钥匙串授权。
LOCAL_SIGN_IDENTITY="Luma Local Dev"
SIGNING_KEYCHAIN="$HOME/Library/Keychains/LumaDev.keychain-db"
SIGNING_PASS_FILE="$HOME/.luma-signing/pass"

ensure_local_signing() {
    OPENSSL="$(command -v openssl || true)"
    [ -n "$OPENSSL" ] || return 1
    mkdir -p "$HOME/.luma-signing" && chmod 700 "$HOME/.luma-signing"
    if [ ! -f "$SIGNING_PASS_FILE" ]; then
        "$OPENSSL" rand -hex 16 > "$SIGNING_PASS_FILE" || return 1
        chmod 600 "$SIGNING_PASS_FILE"
    fi
    PASS="$(cat "$SIGNING_PASS_FILE")"
    # 钥匙串口令与 pass 文件对不上（pass 被重建过）时删掉重建一把。
    # 不能悄悄退回 ad-hoc：ad-hoc 的代码身份等于二进制哈希，每次重编译 macOS 都当成新 App，
    # 完全磁盘访问、钥匙串「始终允许」这类授权会全部失效。
    if [ -f "$SIGNING_KEYCHAIN" ] \
        && ! security unlock-keychain -p "$PASS" "$SIGNING_KEYCHAIN" >/dev/null 2>&1; then
        echo "本地签名钥匙串无法解锁，重建中…"
        security delete-keychain "$SIGNING_KEYCHAIN" >/dev/null 2>&1 || true
        rm -f "$SIGNING_KEYCHAIN"
    fi
    if [ ! -f "$SIGNING_KEYCHAIN" ]; then
        security create-keychain -p "$PASS" "$SIGNING_KEYCHAIN" || return 1
        security unlock-keychain -p "$PASS" "$SIGNING_KEYCHAIN" || return 1
        TMP="$(mktemp -d)"
        cat > "$TMP/req.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = $LOCAL_SIGN_IDENTITY
[v3]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CNF
        "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/req.cnf" \
            -keyout "$TMP/key.pem" -out "$TMP/cert.pem" >/dev/null 2>&1 \
            || { rm -rf "$TMP"; return 1; }
        if ! "$OPENSSL" pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
                -out "$TMP/id.p12" -passout "pass:$PASS" >/dev/null 2>&1; then
            "$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
                -out "$TMP/id.p12" -passout "pass:$PASS" >/dev/null 2>&1 \
                || { rm -rf "$TMP"; return 1; }
        fi
        security import "$TMP/id.p12" -k "$SIGNING_KEYCHAIN" -P "$PASS" \
            -T /usr/bin/codesign >/dev/null || { rm -rf "$TMP"; return 1; }
        security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" \
            "$SIGNING_KEYCHAIN" >/dev/null
        rm -rf "$TMP"
    fi
    security unlock-keychain -p "$PASS" "$SIGNING_KEYCHAIN" >/dev/null 2>&1 || return 1

    # `security list-keychains` 会把多个路径放在同一行并用引号包裹。之前按行解析会把
    # 「路径A 路径B」当成一个条目写进搜索列表，导致 login.keychain-db 实际上不在列表里：
    # App 写入钥匙串成功，但 SecItem* 永远读不到（表现为设置不保存、反复弹授权）。
    # 这里按引号拆分、一行一个路径，并且只在文件真实存在时写入列表。
    kc_paths() {
        security list-keychains -d user | sed -e 's/^[[:space:]]*//' | awk '
            {
                if (index($0, "\"") > 0) {
                    n = split($0, parts, "\"")
                    for (i = 2; i <= n; i += 2) print parts[i]
                } else if (NF > 0) {
                    print $0
                }
            }'
    }
    LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
    [ -f "$LOGIN_KEYCHAIN" ] || LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain"

    OLD_IFS=$IFS
    IFS='
'
    set --
    if [ -f "$LOGIN_KEYCHAIN" ]; then set -- "$LOGIN_KEYCHAIN"; fi
    for kc in $(kc_paths); do
        [ -f "$kc" ] || continue
        [ "$kc" = "$LOGIN_KEYCHAIN" ] && continue
        [ "$kc" = "$SIGNING_KEYCHAIN" ] && continue
        set -- "$@" "$kc"
    done
    IFS=$OLD_IFS
    set -- "$@" "$SIGNING_KEYCHAIN"
    security list-keychains -d user -s "$@"

    security find-identity -p codesigning "$SIGNING_KEYCHAIN" 2>/dev/null \
        | grep -q "$LOCAL_SIGN_IDENTITY"
}

# 对 App 包签名：有开发者证书时用 hardened runtime + entitlements，
# 否则用固定本地身份；两者都不可用时退回 ad-hoc。
sign_app_bundle() {
    APP_PATH="$1"
    APPEX="$APP_PATH/Contents/PlugIns/LumaWidget.appex"
    if [ -n "${CODESIGN_IDENTITY:-}" ]; then
        codesign --force --deep --options runtime --timestamp \
            --entitlements Resources/Luma.entitlements \
            --sign "$CODESIGN_IDENTITY" "$APP_PATH"
        # --deep 会重签小组件并丢掉它的 entitlements：单独补签后再封一次外层。
        if [ -d "$APPEX" ]; then
            codesign --force --options runtime --timestamp \
                --entitlements Resources/LumaWidget.entitlements \
                --sign "$CODESIGN_IDENTITY" "$APPEX"
            codesign --force --options runtime --timestamp \
                --sign "$CODESIGN_IDENTITY" "$APP_PATH"
        fi
    elif ensure_local_signing; then
        codesign --force --deep --sign "$LOCAL_SIGN_IDENTITY" "$APP_PATH"
        if [ -d "$APPEX" ]; then
            codesign --force --sign "$LOCAL_SIGN_IDENTITY" \
                --entitlements Resources/LumaWidget.entitlements "$APPEX"
            codesign --force --sign "$LOCAL_SIGN_IDENTITY" "$APP_PATH"
        fi
        echo "已用固定本地身份签名（${LOCAL_SIGN_IDENTITY}）：重新编译不再重复弹钥匙串授权"
    else
        codesign --force --deep --sign - "$APP_PATH" >/dev/null 2>&1 || true
    fi
}

# 三个运行时随包内置（rqbit ~35MB、onnxruntime ~16MB、whisper ~41MB）。
# 统一放到 Resources/Models/Runtimes 下，与 App 内下载安装是同一套目录口径，
# 因此「内置」与「下载」两条路共用同一个查找逻辑；大模型仍按需下载。
ONNX_RUNTIME_VERSION="1.20.1"
ONNX_RUNTIME_DIR="Vendor/onnxruntime"
ONNX_RUNTIME_LIB="$ONNX_RUNTIME_DIR/lib/libonnxruntime.$ONNX_RUNTIME_VERSION.dylib"
RUN_TIMES_REL="Contents/Resources/Models/Runtimes"
fetch_onnx_runtime() {
    [ -f "$ONNX_RUNTIME_LIB" ] && return 0
    echo "下载 ONNX Runtime（自动字幕翻译用）…"
    work="$(mktemp -d)"
    fetched=0
    for url in \
        "https://gh-proxy.com/https://github.com/microsoft/onnxruntime/releases/download/v$ONNX_RUNTIME_VERSION/onnxruntime-osx-universal2-$ONNX_RUNTIME_VERSION.tgz" \
        "https://github.com/microsoft/onnxruntime/releases/download/v$ONNX_RUNTIME_VERSION/onnxruntime-osx-universal2-$ONNX_RUNTIME_VERSION.tgz"; do
        if curl -fsSL --retry 2 --max-time 600 -o "$work/ort.tgz" "$url"; then fetched=1; break; fi
    done
    if [ "$fetched" != "1" ]; then
        rm -rf "$work"
        echo "警告：下载 ONNX Runtime 失败，本次不内置（首次点字幕会提示下载）"
        return 0
    fi
    tar -xzf "$work/ort.tgz" -C "$work"
    mkdir -p "$ONNX_RUNTIME_DIR/lib"
    cp "$work/onnxruntime-osx-universal2-$ONNX_RUNTIME_VERSION/lib/libonnxruntime.$ONNX_RUNTIME_VERSION.dylib" \
        "$ONNX_RUNTIME_LIB"
    # 许可证随包分发（MIT + 第三方声明），和 FFmpeg-NOTICE 一个口径。
    cp "$work/onnxruntime-osx-universal2-$ONNX_RUNTIME_VERSION/LICENSE" "$ONNX_RUNTIME_DIR/" 2>/dev/null || true
    cp "$work/onnxruntime-osx-universal2-$ONNX_RUNTIME_VERSION/ThirdPartyNotices.txt" "$ONNX_RUNTIME_DIR/" 2>/dev/null || true
    # 未 strip 的通用 dylib 有 52MB，strip 后约 34MB。
    xcrun strip -x "$ONNX_RUNTIME_LIB" 2>/dev/null || true
    rm -rf "$work"
}
# 直播字幕的 whisper.cpp（识别）：官方只发静态 XCFramework 与 Windows 二进制，
# 但 macOS 切片里是动态库（whisper.framework，4.3MB），同样运行时 dlopen。
WHISPER_VERSION="1.7.6"
WHISPER_DIR="Vendor/whisper"
WHISPER_FRAMEWORK="$WHISPER_DIR/whisper.framework"
fetch_whisper() {
    [ -d "$WHISPER_FRAMEWORK" ] && return 0
    echo "下载 whisper.cpp 运行时（自动字幕识别用）…"
    work="$(mktemp -d)"
    fetched=0
    for url in \
        "https://gh-proxy.com/https://github.com/ggml-org/whisper.cpp/releases/download/v$WHISPER_VERSION/whisper-v$WHISPER_VERSION-xcframework.zip" \
        "https://github.com/ggml-org/whisper.cpp/releases/download/v$WHISPER_VERSION/whisper-v$WHISPER_VERSION-xcframework.zip"; do
        if curl -fsSL --retry 2 --max-time 900 -o "$work/w.zip" "$url"; then fetched=1; break; fi
    done
    if [ "$fetched" != "1" ]; then
        rm -rf "$work"
        echo "警告：下载 whisper.cpp 失败，本次不内置（首次点字幕会提示下载）"
        return 0
    fi
    unzip -q "$work/w.zip" -d "$work"
    mkdir -p "$WHISPER_DIR"
    cp -R "$work/build-apple/whisper.xcframework/macos-arm64_x86_64/whisper.framework" "$WHISPER_DIR/"
    rm -rf "$work"
}
install_whisper() {
    target="$1"
    fetch_whisper
    [ -d "$WHISPER_FRAMEWORK" ] || return 0
    mkdir -p "$target/$RUN_TIMES_REL/whisper"
    rm -rf "$target/$RUN_TIMES_REL/whisper/whisper.framework"
    cp -R "$WHISPER_FRAMEWORK" "$target/$RUN_TIMES_REL/whisper/"
    cat > "$target/Contents/Resources/Whisper-NOTICE.txt" <<'NOTICE'
本应用内置 whisper.cpp（MIT License），用于直播频道的语音识别。

- whisper.cpp — MIT · https://github.com/ggml-org/whisper.cpp
- ggml — MIT · https://github.com/ggml-org/ggml

识别模型（ggml-*.bin）由用户按需下载，不随安装包分发。
whisper.cpp 的模型权重来自 OpenAI Whisper（MIT）。
NOTICE
}
install_onnx_runtime() {
    target="$1"
    fetch_onnx_runtime
    [ -f "$ONNX_RUNTIME_LIB" ] || return 0
    mkdir -p "$target/$RUN_TIMES_REL/onnxruntime/lib"
    cp "$ONNX_RUNTIME_LIB" "$target/$RUN_TIMES_REL/onnxruntime/lib/"
    for doc in LICENSE ThirdPartyNotices.txt; do
        [ -f "$ONNX_RUNTIME_DIR/$doc" ] || continue
        case "$doc" in
            LICENSE) cp "$ONNX_RUNTIME_DIR/$doc" "$target/Contents/Resources/ONNX-Runtime-LICENSE.txt" ;;
            *) cp "$ONNX_RUNTIME_DIR/$doc" "$target/Contents/Resources/ONNX-Runtime-ThirdPartyNotices.txt" ;;
        esac
    done
}

# BT 引擎 rqbit：只负责 DHT / tracker / piece 选择，把种子暴露成 Range HTTP 端点；
# 播放仍走内置 ffmpeg 的转封装链路。
RQBit_DIR="Vendor/rqbit"
RQBit_URL="https://github.com/ikatson/rqbit/releases/download/v9.1.0/rqbit-osx-universal"
fetch_rqbit() {
    [ -x "$RQBit_DIR/rqbit" ] && return 0
    echo "下载 rqbit（磁力播放用）…"
    mkdir -p "$RQBit_DIR"
    if ! curl -fsSL --retry 3 --max-time 900 -o "$RQBit_DIR/rqbit" "$RQBit_URL"; then
        rm -f "$RQBit_DIR/rqbit"
        echo "警告：下载 rqbit 失败，本次不内置（首次点磁力会提示下载）"
    fi
}
install_rqbit() {
    target="$1"
    fetch_rqbit
    [ -x "$RQBit_DIR/rqbit" ] || return 0
    mkdir -p "$target/$RUN_TIMES_REL/rqbit"
    cp "$RQBit_DIR/rqbit" "$target/$RUN_TIMES_REL/rqbit/rqbit"
    chmod +x "$target/$RUN_TIMES_REL/rqbit/rqbit"
}

# ./build.sh preview —— 快速预览：只增量编译并替换 Luma.app 里的可执行文件，然后重启 App。
# 不复制资源、不打包 zip：改一两个文件通常 1~2 分钟就能直接看到界面。
# 替换二进制后仍会用固定本地身份重新签名，保证钥匙串授权跨构建保留。
if [ "${1:-}" = "preview" ]; then
    # preview / debug 绝不能写进 build/Luma.app：那是发布产物的位置。
    # 之前预览和发布共用同一个路径，跑一次预览就把 425MB 的 release 通用包换成了
    # arm64 单架构包（连 build-info.json 都还是上一次的），发出去的「release」其实是开发包。
    APP="build/preview/Luma.app"
    EXEC="Luma"
    mkdir -p build/preview
    if [ ! -d "$APP/Contents/MacOS" ]; then
        if [ -d "build/Luma.app/Contents/MacOS" ]; then
            echo "以发布包为底复制一份预览包 ${APP} …"
            ditto build/Luma.app "$APP"
        else
            echo "还没有完整的包，先跑一次完整构建…"
            ./build.sh release
            ditto build/Luma.app "$APP"
        fi
    fi
    echo "快速增量编译…"
    # 必须配 --build-system native：新的 Swift Build 引擎不支持关掉 WMO，
    # 会报 "unable to open dependencies file …-primary.d" 而失败。
    swift build -c release -Xswiftc -no-whole-module-optimization \
        --build-system native --product Luma
    BIN_PATH="$(swift build -c release --build-system native --show-bin-path)/Luma"
    cp "$BIN_PATH" "$APP/Contents/MacOS/$EXEC"
    chmod +x "$APP/Contents/MacOS/$EXEC"
    # 预览包也去符号：SwiftPM 的 release 产物自带 DWARF，不 strip 会比发布包还大
    # （460MB vs 425MB），复制到 /Applications 也慢。
    xcrun strip -x "$APP/Contents/MacOS/$EXEC" 2>/dev/null || true
    # 清单也要跟仓库同步：NSBonjourServices 之类改过却只换二进制的话，
    # 局域网发现会被系统按旧清单直接拒绝。
    cp Resources/Info.plist "$APP/Contents/Info.plist"
    # 模型清单也要跟仓库同步：只换二进制时清单还是打包时那份，
    # 点「下载」会报「清单中没有该组件的下载地址」。
    if [ -f Resources/Models/manifest.json ]; then
        mkdir -p "$APP/Contents/Resources/Models"
        cp Resources/Models/manifest.json "$APP/Contents/Resources/Models/manifest.json"
    fi
    # SigLIP2 的词表 / 标签随包内置，安装时并入模型目录：预览包也得有，
    # 否则点「图像理解」下载完会卡在「缺少 SigLIP2Assets」。
    if [ -d Resources/Models/SigLIP2Assets ] \
        && [ ! -d "$APP/Contents/Resources/Models/SigLIP2Assets" ]; then
        mkdir -p "$APP/Contents/Resources/Models"
        cp -R Resources/Models/SigLIP2Assets "$APP/Contents/Resources/Models/"
    fi
    # 桌面小组件（D1）：完整构建时已放入 appex，这里同步替换里面的可执行文件。
    APPEX="$APP/Contents/PlugIns/LumaWidget.appex"
    if [ -d "$APPEX" ]; then
        if swift build -c release -Xswiftc -no-whole-module-optimization \
            --build-system native --product LumaWidget; then
            WIDGET_BIN="$(swift build -c release --build-system native --show-bin-path)/LumaWidget"
            cp "$WIDGET_BIN" "$APPEX/Contents/MacOS/LumaWidget"
            chmod +x "$APPEX/Contents/MacOS/LumaWidget"
        else
            echo "警告：小组件编译失败，沿用上一次的 LumaWidget.appex"
        fi
    fi
    # 预览包也要自己能说清楚身份：不然又是一堆「这包到底是 release 还是 debug」。
    cat > "$APP/Contents/Resources/build-info.json" <<JSON
{
  "version": "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")",
  "build": "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")",
  "configuration": "preview",
  "architectures": "$(uname -m)",
  "commit": "$(git rev-parse --short HEAD 2>/dev/null || echo unknown)",
  "builtAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON
    # 只替换可执行文件会让包签名失效、回到 ad-hoc 身份：钥匙串会把新包当成另一个
    # App，登录 Cookie / 网盘凭据或统一凭据条目又会逐项弹授权。这里重新签一次。
    install_rqbit "$APP"
    install_onnx_runtime "$APP"
    install_whisper "$APP"
    sign_app_bundle "$APP"
    # 只替换仓库里的包会让「点 Dock 图标启动的那个」一直是旧版本：
    # App 被装到 /Applications 之后，preview 改了像没改。这里一并同步过去。
    INSTALLED="/Applications/Luma.app"
    if [ -d "$INSTALLED" ] && [ "$(cd "$INSTALLED" 2>/dev/null && pwd -P)" != "$(cd "$APP" && pwd -P)" ]; then
        rm -rf "$INSTALLED" && ditto "$APP" "$INSTALLED" \
            && echo "已同步到 $INSTALLED" \
            || echo "同步到 $INSTALLED 失败（可忽略，手动复制即可）"
    fi
    echo "重启 $APP …"
    osascript -e 'quit app "Luma"' >/dev/null 2>&1 || true
    pkill -x Luma >/dev/null 2>&1 || true
    sleep 1
    if [ -d "$INSTALLED" ]; then open "$INSTALLED"; else open "$APP"; fi
    exit 0
fi

CONFIG="${1:-release}"
# 只有 release 写 build/Luma.app；debug 等其它配置各自单独一个目录，
# 免得一次 `./build.sh debug` 就把发布包替换掉。
case "$CONFIG" in
    release) APP="build/Luma.app" ;;
    *) APP="build/$CONFIG/Luma.app" ;;
esac
EXEC="Luma"
if [ "${PACKAGE:-0}" = "1" ] && [ "$CONFIG" != "release" ]; then
    echo "只有 release 构建能出发布 zip（当前 CONFIG=$CONFIG）"
    exit 1
fi

# 发布包默认出通用二进制：Apple 芯片 + Intel 都能跑。
# 只在本机调试时可以 ARCHS=arm64 ./build.sh release 跳过 Intel 那一份。
ARCHS="${ARCHS:-arm64 x86_64}"

BUILT_BINS=""
BUILT_WIDGET_BINS=""
# 新的构建引擎（native）把不同 `--triple` 的产物写进同一个 `Products/Release` 目录：
# 先各自拷一份再编下一个架构，否则后一个架构会覆盖前一个，lipo 只会拿到同一个文件两次
# （报 `same architectures found`）。
# 按配置分目录暂存：release 与 debug 同时构建时互不删除对方的切片。
STAGE_DIR="build/arch-bins-$CONFIG"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"
for arch in $ARCHS; do
    TRIPLE="${arch}-apple-macosx14.0"
    echo "编译 ${arch}（${TRIPLE}）…"
    if ! swift build -c "$CONFIG" --product Luma --triple "$TRIPLE"; then
        echo "编译 ${arch} 失败"
        exit 1
    fi
    ARCH_BIN="$(swift build -c "$CONFIG" --triple "$TRIPLE" --show-bin-path)/Luma"
    if [ ! -x "$ARCH_BIN" ]; then
        echo "找不到 $arch 产物：$ARCH_BIN"
        exit 1
    fi
    # 防串配置：Release 构建只能取 Release 产物。曾经出现过 SwiftPM 并发等待后
    # 把 Debug 产物当成 Release 打进包里的情况（产物 2× 大、性能也差）。
    case "$CONFIG:$ARCH_BIN" in
        release:*/Release/*|debug:*/Debug/*) ;;
        *)
            echo "配置与产物路径不匹配（CONFIG=$CONFIG）：$ARCH_BIN"
            exit 1
            ;;
    esac
    cp "$ARCH_BIN" "$STAGE_DIR/Luma-$arch"
    BUILT_BINS="$BUILT_BINS $STAGE_DIR/Luma-$arch"
    # 桌面小组件（D1）：与主程序同架构，装进 appex。
    if swift build -c "$CONFIG" --product LumaWidget --triple "$TRIPLE"; then
        WIDGET_BIN="$(swift build -c "$CONFIG" --triple "$TRIPLE" --show-bin-path)/LumaWidget"
        if [ -x "$WIDGET_BIN" ]; then
            cp "$WIDGET_BIN" "$STAGE_DIR/LumaWidget-$arch"
            BUILT_WIDGET_BINS="$BUILT_WIDGET_BINS $STAGE_DIR/LumaWidget-$arch"
        fi
    else
        echo "警告：${arch} 小组件编译失败"
    fi
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# shellcheck disable=SC2086
lipo -create $BUILT_BINS -output "$APP/Contents/MacOS/$EXEC"
lipo -info "$APP/Contents/MacOS/$EXEC"
# 发布包必须去符号：未 strip 的通用二进制约 320MB，strip 后约 110MB。
# 这里在签名之前处理，否则会破坏后面 sign_app_bundle 生成的签名。
xcrun strip -x "$APP/Contents/MacOS/$EXEC" 2>/dev/null || true
cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 构建自证：包里带一份 build-info.json，打开就能看到这次是 release 还是 debug、
# 哪几个架构、哪个提交。避免再出现「这个包到底是哪一种」的争论。
cat > "$APP/Contents/Resources/build-info.json" <<JSON
{
  "version": "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")",
  "build": "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")",
  "configuration": "$CONFIG",
  "architectures": "$ARCHS",
  "commit": "$(git rev-parse --short HEAD 2>/dev/null || echo unknown)",
  "builtAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
JSON
# 桌面小组件（D1）：LumaWidget.appex 放进 PlugIns，签名交给后面的 --deep。
if [ -n "$BUILT_WIDGET_BINS" ]; then
    APPEX="$APP/Contents/PlugIns/LumaWidget.appex"
    mkdir -p "$APPEX/Contents/MacOS"
    # shellcheck disable=SC2086
    lipo -create $BUILT_WIDGET_BINS -output "$APPEX/Contents/MacOS/LumaWidget"
    xcrun strip -x "$APPEX/Contents/MacOS/LumaWidget" 2>/dev/null || true
    chmod +x "$APPEX/Contents/MacOS/LumaWidget"
    cp Resources/WidgetInfo.plist "$APPEX/Contents/Info.plist"
    echo "已打包小组件：$APPEX"
else
    echo "警告：没有可用的 LumaWidget 产物，本次不打包桌面小组件"
fi
if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f Resources/PrivacyInfo.xcprivacy ]; then
    cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"
fi
# 网盘产品图标（阿里云盘 / 百度网盘 / 夸克网盘 / 115）。
if [ -d Resources/CloudIcons ]; then
    mkdir -p "$APP/Contents/Resources/CloudIcons"
    cp Resources/CloudIcons/*.png "$APP/Contents/Resources/CloudIcons/"
fi

# 星图资料库（catalog.sqlite）不再随安装包内置：由用户从菜单「星图 › 加载星图资料库…」手动选择。
# 仓库里的 Resources/Catalog 只供 Tools/catalog_build 生成与本地调试使用。
# 只内置轻量小模型（YOLO、地点库）。SigLIP2 由用户在设置里按需下载，
# 避免安装包无谓增加几百 MB；开发期 `swift run` 仍会回退读取仓库里的完整模型。
# 注意仓库里的目录叫 SigLIP2Assets：只写 SigLIP2 会漏掉它（历史 bug）。
if [ -d Resources/Models ]; then
    mkdir -p "$APP/Contents/Resources/Models"
    for item in Resources/Models/*; do
        case "$(basename "$item")" in
            # 只跳过下载的 SigLIP2 编码器；SigLIP2Assets（词表 / 标签，9.5MB）
            # 是安装时并入模型目录的必要文件，必须随包。
            SigLIP2) continue ;;
        esac
        cp -R "$item" "$APP/Contents/Resources/Models/"
    done
fi
chmod +x "$APP/Contents/MacOS/$EXEC"

# MKV / AVI 等容器系统无法解码，App 内置 ffmpeg / ffprobe 负责转封装与抽帧。
# 首选把 Homebrew 的 ffmpeg-full（带 libplacebo）连同全部 dylib 与 MoltenVK 打进来：
# 杜比视界 Profile 5 的 DOVI RPU 只有 libplacebo 能应用，打进包内用户无需自行安装。
# 没装 ffmpeg-full 时退回静态包（带 zscale + tonemap，HDR10 / HLG 可用，P5 会偏绿）。
FFMPEG_DIR="Vendor/ffmpeg"
mkdir -p "$FFMPEG_DIR"
case "$(uname -m)" in
    arm64)
        FFMPEG_URL="https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/snapshot/ffmpeg.zip"
        FFPROBE_URL="https://registry.npmjs.org/@ffprobe-installer/darwin-arm64/-/darwin-arm64-5.0.1.tgz"
        ;;
    *)
        FFMPEG_URL="https://ffmpeg.martin-riedl.de/redirect/latest/macos/amd64/snapshot/ffmpeg.zip"
        FFPROBE_URL="https://registry.npmjs.org/@ffprobe-installer/darwin-x64/-/darwin-x64-5.1.0.tgz"
        ;;
esac
fetch_ffmpeg() {
    dest="$FFMPEG_DIR/ffmpeg"
    if [ -x "$dest" ]; then
        # 旧静态包不含 zscale：检测到缺滤镜就重新下载，避免发布不具备 HDR 映射能力的包。
        if "$dest" -hide_banner -filters 2>/dev/null | grep -q "zscale"; then return 0; fi
        echo "内置 ffmpeg 缺少 zscale，重新下载…"
        rm -f "$dest"
    fi
    echo "下载内置 ffmpeg …"
    work="$(mktemp -d)"
    if ! curl -fsSL --retry 3 --max-time 900 -o "$work/ffmpeg.zip" "$FFMPEG_URL"; then
        echo "警告：下载 ffmpeg 失败，本次构建不内置（运行时回退系统 ffmpeg）"
        rm -rf "$work"
        return 0
    fi
    unzip -q -o "$work/ffmpeg.zip" -d "$work"
    if [ ! -f "$work/ffmpeg" ]; then
        echo "警告：压缩包内未找到 ffmpeg"
        rm -rf "$work"
        return 0
    fi
    cp "$work/ffmpeg" "$dest"
    chmod +x "$dest"
    rm -rf "$work"
    if ! "$dest" -hide_banner -filters 2>/dev/null | grep -q "zscale"; then
        echo "警告：内置 ffmpeg 不含 zscale，HDR 色调映射将不可用"
    fi
}
fetch_probe() {
    dest="$FFMPEG_DIR/ffprobe"
    if [ -x "$dest" ]; then return 0; fi
    echo "下载内置 ffprobe …"
    work="$(mktemp -d)"
    if ! curl -fsSL --retry 3 --max-time 600 -o "$work/pkg.tgz" "$FFPROBE_URL"; then
        echo "警告：下载 ffprobe 失败，本次构建不内置（运行时回退系统 ffprobe）"
        rm -rf "$work"
        return 0
    fi
    tar -xzf "$work/pkg.tgz" -C "$work"
    cp "$work/package/ffprobe" "$dest"
    chmod +x "$dest"
    rm -rf "$work"
}
# Intel 版内置 ffmpeg：静态包（带 zscale，不含 libplacebo），与 Apple 芯片的 ffmpeg-full 分目录存放。
# 缓存在 Vendor/ffmpeg/intel，重复构建不会重新下载。
INTEL_FFMPEG_URL="https://ffmpeg.martin-riedl.de/redirect/latest/macos/amd64/snapshot/ffmpeg.zip"
INTEL_FFPROBE_URL="https://registry.npmjs.org/@ffprobe-installer/darwin-x64/-/darwin-x64-5.1.0.tgz"
INTEL_CACHE="$FFMPEG_DIR/intel"
fetch_intel_ffmpeg() {
    dest="$INTEL_CACHE/ffmpeg"
    if [ -x "$dest" ]; then return 0; fi
    mkdir -p "$INTEL_CACHE"
    echo "下载 Intel 内置 ffmpeg …"
    work="$(mktemp -d)"
    if ! curl -fsSL --retry 3 --max-time 900 -o "$work/ffmpeg.zip" "$INTEL_FFMPEG_URL"; then
        echo "警告：下载 Intel ffmpeg 失败，Intel 机器上将回退系统 ffmpeg"
        rm -rf "$work"
        return 0
    fi
    unzip -q -o "$work/ffmpeg.zip" -d "$work"
    if [ -f "$work/ffmpeg" ]; then
        cp "$work/ffmpeg" "$dest"
        chmod +x "$dest"
    fi
    rm -rf "$work"
    if [ -x "$dest" ] && ! "$dest" -hide_banner -filters 2>/dev/null | grep -q zscale; then
        echo "提示：Intel 内置 ffmpeg 不含 zscale，Intel 机器上的 HDR 映射会退回系统 ffmpeg"
    fi
}
fetch_intel_probe() {
    dest="$INTEL_CACHE/ffprobe"
    if [ -x "$dest" ]; then return 0; fi
    mkdir -p "$INTEL_CACHE"
    echo "下载 Intel 内置 ffprobe …"
    work="$(mktemp -d)"
    if ! curl -fsSL --retry 3 --max-time 600 -o "$work/pkg.tgz" "$INTEL_FFPROBE_URL"; then
        echo "警告：下载 Intel ffprobe 失败，Intel 机器上将回退系统 ffprobe"
        rm -rf "$work"
        return 0
    fi
    tar -xzf "$work/pkg.tgz" -C "$work"
    if [ -f "$work/package/ffprobe" ]; then
        cp "$work/package/ffprobe" "$dest"
        chmod +x "$dest"
    fi
    rm -rf "$work"
}

# 优先打包带 libplacebo 的 ffmpeg-full：杜比视界 Profile 5 的 DOVI RPU 只有它能应用。
# 找不到时退回原来的静态 ffmpeg（P5 会偏绿，其余 SDR / HDR10 照常）。
# 优先使用 Vendor 里已生成的杜比视界运行时（ffmpeg-full + libplacebo + MoltenVK + 全部 dylib）。
# 缺失时调用 Tools/build/make_vendor_runtime.sh 从本机 Homebrew 现场生成一份；
# 都没有才退回静态包（带 zscale + tonemap，HDR10 / HLG 可用，P5 会偏绿）。
DV_RUNTIME="Vendor/ffmpeg-dv"
BUNDLED_DV=0
if [ ! -x "$DV_RUNTIME/bin/ffmpeg" ]; then
    sh Tools/build/make_vendor_runtime.sh >/dev/null 2>&1 || true
fi
if [ -x "$DV_RUNTIME/bin/ffmpeg" ]; then
    echo "复制杜比视界运行时（ffmpeg-full + libplacebo + MoltenVK）…"
    cp -R "$DV_RUNTIME/bin" "$DV_RUNTIME/lib" "$APP/Contents/Resources/"
    if [ -f "$DV_RUNTIME/VERSIONS.txt" ]; then
        cp "$DV_RUNTIME/VERSIONS.txt" "$APP/Contents/Resources/FFmpeg-VERSIONS.txt"
    fi
    BUNDLED_DV=1
fi

if [ "$BUNDLED_DV" = "0" ]; then
    fetch_ffmpeg
    fetch_probe
    if [ -x "$FFMPEG_DIR/ffmpeg" ] && [ -x "$FFMPEG_DIR/ffprobe" ]; then
        mkdir -p "$APP/Contents/Resources/bin"
        cp "$FFMPEG_DIR/ffmpeg" "$FFMPEG_DIR/ffprobe" "$APP/Contents/Resources/bin/"
        chmod +x "$APP/Contents/Resources/bin/ffmpeg" "$APP/Contents/Resources/bin/ffprobe"
    fi
fi

# Intel（x86_64）内置静态 ffmpeg / ffprobe：只有通用包（含 x86_64）才需要。
# 运行时按架构选择目录（见 VideoSupport.bundledBinaryDirectory）。
if echo " $ARCHS " | grep -q " x86_64 "; then
    fetch_intel_ffmpeg
    fetch_intel_probe
    if [ -x "$INTEL_CACHE/ffmpeg" ] && [ -x "$INTEL_CACHE/ffprobe" ]; then
        mkdir -p "$APP/Contents/Resources/bin-x86_64"
        cp "$INTEL_CACHE/ffmpeg" "$INTEL_CACHE/ffprobe" "$APP/Contents/Resources/bin-x86_64/"
        chmod +x "$APP/Contents/Resources/bin-x86_64/ffmpeg" "$APP/Contents/Resources/bin-x86_64/ffprobe"
    fi
fi

# 三个运行时（rqbit / onnxruntime / whisper）内置到 Resources/Models/Runtimes，
# 与 App 内下载安装同一套目录口径；缺哪个只是对应功能先不可用。
install_rqbit "$APP"
install_onnx_runtime "$APP"
install_whisper "$APP"

# 内置二进制必须先单独签名（hardened runtime 不允许未签名的嵌套可执行文件）。
# dylib 要在 ffmpeg / ffprobe 之前签，最后再签外层 App。
sign_nested() {
    if [ -n "${CODESIGN_IDENTITY:-}" ]; then
        codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$1"
    else
        codesign --force --sign - "$1" >/dev/null 2>&1 || true
    fi
}
if [ -d "$APP/$RUN_TIMES_REL/whisper/whisper.framework" ]; then
    sign_nested "$APP/$RUN_TIMES_REL/whisper/whisper.framework"
fi
for library in "$APP/$RUN_TIMES_REL/onnxruntime/lib"/*.dylib; do
    [ -e "$library" ] || continue
    sign_nested "$library"
done
for binary in "$APP/Contents/Resources/bin/ffmpeg" "$APP/Contents/Resources/bin/ffprobe" \
              "$APP/Contents/Resources/bin-x86_64/ffmpeg" "$APP/Contents/Resources/bin-x86_64/ffprobe" \
              "$APP/$RUN_TIMES_REL/rqbit/rqbit"; do
    [ -x "$binary" ] || continue
    sign_nested "$binary"
done

# 打包了 GPL 组件（ffmpeg-full / x264 / x265）时随包附带许可与源码说明。
if [ "$BUNDLED_DV" = "1" ]; then
    cat > "$APP/Contents/Resources/FFmpeg-NOTICE.txt" <<'NOTICE'
本应用内置 FFmpeg 及其依赖，用于视频转封装与 HDR / 杜比视界色调映射。

组件与许可：
- FFmpeg 9.0.2 — GPL-3.0-or-later · https://ffmpeg.org
- libplacebo — LGPL-2.1-or-later · https://code.videolan.org/videolan/libplacebo
- MoltenVK — Apache-2.0 · https://github.com/KhronosGroup/MoltenVK
- x264 / x265 — GPL-2.0 / GPL-3.0
- 其余依赖（aom、dav1d、svt-av1、rav1e、libvpx、opus、zimg 等）许可见各自项目主页

对应源码：
https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz
https://github.com/Homebrew/homebrew-core/blob/HEAD/Formula/f/ffmpeg-full.rb

如需完整对应源码包，请联系分发者。
NOTICE
fi


# 有开发者证书时使用 hardened runtime + entitlements；否则用固定本地身份签名。
sign_app_bundle "$APP"

# 完整 release 构建也同步到 /Applications：用户点 Dock 打开的是刚构建的发布包，
# 而不是上一次 preview 留下的副本（两个包的 build-info.json 会标出各自身份）。
INSTALLED="/Applications/Luma.app"
if [ "$CONFIG" = "release" ] && [ -d "$INSTALLED" ] \
    && [ "$(cd "$INSTALLED" 2>/dev/null && pwd -P)" != "$(cd "$APP" && pwd -P)" ]; then
    rm -rf "$INSTALLED" && ditto "$APP" "$INSTALLED" \
        && echo "已同步到 ${INSTALLED}（release）" \
        || echo "同步到 $INSTALLED 失败（可忽略，手动复制即可）"
fi

# 可选：打包 zip。PACKAGE=1 ./build.sh
# 产物统一落在 build/：一级目录只放源码与配置，zip / App 都不在根目录。
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist 2>/dev/null || echo 0)"
mkdir -p build
ZIP="build/Luma-${VERSION}-macOS.zip"
if [ "${PACKAGE:-0}" = "1" ]; then
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    # 安装说明随包附带：Gatekeeper 放行步骤、系统要求都在这一份里。
    if [ -f "Resources/Install-README.txt" ]; then
        zip -g -j "$ZIP" "Resources/Install-README.txt" >/dev/null
    fi
    echo "已打包 $ZIP"
fi

# 可选：公证。需要开发者账号与 app-specific password：
# APPLE_ID=... TEAM_ID=... APP_PASSWORD=... NOTARIZE=1 CODESIGN_IDENTITY="Developer ID Application: ..." ./build.sh
if [ "${NOTARIZE:-0}" = "1" ]; then
    : "${APPLE_ID:?NOTARIZE=1 需要 APPLE_ID}"
    : "${TEAM_ID:?NOTARIZE=1 需要 TEAM_ID}"
    : "${APP_PASSWORD:?NOTARIZE=1 需要 APP_PASSWORD（app-specific password）}"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    if [ -f "Resources/Install-README.txt" ]; then
        zip -g -j "$ZIP" "Resources/Install-README.txt" >/dev/null
    fi
    xcrun notarytool submit "$ZIP" \
        --apple-id "$APPLE_ID" --team-id "$TEAM_ID" --password "$APP_PASSWORD" --wait
    xcrun stapler staple "$APP"
    echo "已公证并装订 $APP"
fi

echo "已生成 ${APP}（$(du -sh "$APP" | cut -f1)）"
