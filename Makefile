# 拾光多端开发入口：契约校验、Android 编译、联调主机、两端冒烟。
# iOS 走 XcodeGen（`make ios`），Windows 在 VM 内单独编译，不在这里。

SHELL := /bin/bash
ROOT := $(CURDIR)
ANDROID := $(ROOT)/Luma.Android
HOST_LIB ?= $(ROOT)/docs/design/assets/photos
HOST_PORT ?= 8790
XCODEGEN ?= $(HOME)/tools/xcodegen/bin/xcodegen
# 本机同名模拟器有多个 runtime；不写 OS 时 xcodebuild 会按 latest 解析到没有该机型的版本，直接找不到设备。
# 机型名只作为「人认得的标签」，实际构建用 Tools/dev/sim.sh 换成 UDID：
# 模拟器被重置后它会按名字现建一台，不会让构建直接断掉。
SIM_OS ?= 27.2
SIM_PHONE ?= iPhone 18 Pro Max
# 27.2 上没有 iPad Pro，最新的 Pro 在 26.4 上。
SIM_PAD ?= iPad Pro 13-inch (M5)
SIM_PAD_OS ?= 26.4

IPA_DIR := $(ROOT)/build/ios-ipa

.PHONY: help verify-contract android ios-project ios ios-ipa host-dev smoke-api smoke-android

help:
	@echo "make verify-contract  生成物 check + Mac 编译 + Android 两端 assembleDebug"
	@echo "make android          :mobile / :tv 的 debug APK"
	@echo "make ios              xcodegen + iPhone / iPad 两个 scheme 编译"
	@echo "make ios-ipa          出未签名 ipa（给对方用 Sideloadly 自行重签，7 天有效）"
	@echo "make host-dev         起联调主机（默认图库 docs/design/assets/photos）"
	@echo "make smoke-api        配对 → query → thumb → 401 的接口冒烟"
	@echo "make smoke-android    装包启动，断言手机端读到了图库条目"

# 防「改了 Swift 契约忘同步」：两个生成器 check + Mac 编译 + Android 编译。
verify-contract:
	python3 Tools/contract/gen_kotlin.py --check
	python3 Tools/contract/gen_csharp.py --check
	swift build --product Luma
	$(MAKE) android
	@echo "verify-contract OK"

android:
	cd $(ANDROID) && ./gradlew :mobile:assembleDebug :tv:assembleDebug --console=plain

ios-project:
	cd Apps && $(XCODEGEN) generate --spec project.yml

ios: ios-project
	@xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile \
		-destination "id=$$(Tools/dev/sim.sh '$(SIM_PHONE)' $(SIM_OS))" -quiet build
	@xcodebuild -project Apps/Luma.xcodeproj -scheme LumaPad \
		-destination "id=$$(Tools/dev/sim.sh '$(SIM_PAD)' $(SIM_PAD_OS))" -quiet build

# 出未签名 ipa：没有付费开发者账号时，让对方用 Sideloadly / AltStore 以他自己的
# 免费 Apple ID 重签安装（7 天到期重签一次）。这里不做任何签名，避免半签名的包
# 到了对方机器上装不上。
ios-ipa: ios-project
	rm -rf $(IPA_DIR) build/ipa
	xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile -configuration Release \
		-destination "generic/platform=iOS" -derivedDataPath $(IPA_DIR) \
		CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
		-quiet build
	@APP="$$(find $(IPA_DIR)/Build/Products/Release-iphoneos -maxdepth 1 -name 'LumaMobile.app' | head -1)"; \
	test -n "$$APP" || { echo "没找到 LumaMobile.app，编译失败"; exit 1; }; \
	mkdir -p build/ipa/Payload; \
	cp -R "$$APP" build/ipa/Payload/; \
	VERSION="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$$APP/Info.plist")"; \
	cd build/ipa && ditto -c -k --sequesterRsrc --keepParent Payload "$(ROOT)/build/Luma-$${VERSION}-unsigned.ipa"; \
	echo "已生成 build/Luma-$${VERSION}-unsigned.ipa"

# 装进模拟器并直接打开，方便肉眼验收。
ios-run: ios-project
	@UDID="$$(Tools/dev/sim.sh '$(SIM_PHONE)' $(SIM_OS))"; \
	xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile \
		-destination "id=$$UDID" -quiet build; \
	xcrun simctl boot "$$UDID" >/dev/null 2>&1 || true; \
	open -a "/Applications/Xcode.app/Contents/Applications/DeviceHub.app" 2>/dev/null || open -a Simulator || true; \
	xcrun simctl install "$$UDID" "$$(find $$HOME/Library/Developer/Xcode/DerivedData/Luma-*/Build/Products/Debug-iphonesimulator -maxdepth 1 -name LumaMobile.app | head -1)"; \
	xcrun simctl launch "$$UDID" ai.luma.LumaMobile

host-dev:
	swift run LumaHostDev --library "$(HOST_LIB)" --port $(HOST_PORT)

smoke-api:
	PORT=$(HOST_PORT) Tools/dev/smoke_api.sh "$(HOST_LIB)"

smoke-android:
	Tools/dev/smoke_android.sh

smoke-ios:
	Tools/dev/smoke_ios.sh "$(HOST_LIB)"