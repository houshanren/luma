#!/bin/sh
# 打一个未签名 ipa（iPhone / iPad 各一份）。
#
# 不做任何签名：没有付费账号时，让对方用 Sideloadly / AltStore 以他自己的 Apple ID
# 重签安装。半签名的包换机器就装不上，所以这里明确输出 unsigned。
#
# 用法：Tools/release/make_ipa.sh <scheme> <标签> <DerivedData 目录>
#   Tools/release/make_ipa.sh LumaMobile iPhone build/ios-ipa
#   Tools/release/make_ipa.sh LumaPad    iPad   build/ios-ipa
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCHEME="${1:?scheme}"
LABEL="${2:?标签}"
DERIVED="${3:?DerivedData 目录}"

cd "$ROOT"
xcodebuild -project Apps/Luma.xcodeproj -scheme "$SCHEME" -configuration Release \
    -destination "generic/platform=iOS" -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    -quiet build

APP="$DERIVED/Build/Products/Release-iphoneos/$SCHEME.app"
[ -d "$APP" ] || { echo "没找到 $SCHEME.app，编译失败"; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
STAGE="$ROOT/build/ipa-$LABEL"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"

OUT="$ROOT/build/Luma-$VERSION-$LABEL-unsigned.ipa"
rm -f "$OUT"
(cd "$STAGE" && ditto -c -k --sequesterRsrc --keepParent Payload "$OUT")
echo "已生成 build/Luma-$VERSION-$LABEL-unsigned.ipa"