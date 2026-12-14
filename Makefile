# 拾光多端开发与发版入口。
#
# 一套版本真源（version.json）+ 一套产物归档（dist/）+ 一条门禁（make verify）。
# Mac 发布细节仍在 build.sh 里（签名 / ffmpeg / 公证），Makefile 只负责串起来。
# iOS 走 XcodeGen（make ios），Windows 在 VM 内 dotnet build，不在这里执行。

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
WINDOWS_DIR := $(ROOT)/build/windows-arm64
DOTNET ?= $(shell command -v dotnet 2>/dev/null || echo $(HOME)/.dotnet/dotnet)
VERSION ?= $(shell python3 -c "import json;print(json.load(open('version.json'))['marketing'])" 2>/dev/null)

.PHONY: help gates verify verify-full version-check bump build-all mac-build mac-run android android-release android-test \
	ios-project ios ios-ipa ios-run windows host-dev testkit smoke-api smoke-android smoke-android-tv \
	smoke-ios smoke-all release dist clean-dist live-subtitle-check

help:
	@echo "—— 日常 ——"
	@echo "make gates            纯门禁：版本 / 电视清单 / 共享包边界 / 文档口径 / 契约"
	@echo "make verify           gates + Swift 断言 + Mac 编译（提交前必跑）"
	@echo "make verify-full      verify + Android 两端 + iOS 两 scheme（发版前）"
	@echo "make mac-run          只增量编译并重启 Mac App"
	@echo "make testkit          数据集 / mock 源 / 截图 / 性能基线（Mac 界面）"
	@echo "—— 构建 ——"
	@echo "make build-all        Mac 发布包 + iOS 两 scheme + Android release APK + Windows 主机"
	@echo "make mac-build        Mac 发布包 → 仓库根 Luma-<版本>-macOS.zip"
	@echo "make android          :mobile / :tv 的 debug APK（日常调试）"
	@echo "make android-release  :mobile / :tv 的 release APK（分发用）"
	@echo "make ios              xcodegen + iPhone / iPad 两个 scheme 编译"
	@echo "make ios-ipa          未签名 ipa（无账号旁路；正式内测走 TestFlight）"
	@echo "make windows          构建 Windows 主机命令行 zip（win-arm64）"
	@echo "—— 发版 ——"
	@echo "make bump VERSION=x.y.z   六端版本号一起改（build 默认各 +1）"
	@echo "make version-check        逐端比对版本号"
	@echo "make release              收产物到 dist/<版本>/ + SHA256SUMS + release.json"
	@echo "make smoke-all            api → Android 手机 → Android TV → iOS 模拟器"
	@echo "—— 联调 ——"
	@echo "make host-dev         起联调主机（默认图库 docs/design/assets/photos）"

# ---------- 门禁 ----------

# 不编译的纯门禁：版本号、电视清单、共享包边界、文档口径、契约生成物。
# CI 的 Linux job 与本地 `make verify` 都从这里起步，保证口径只有一份。
gates: version-check
	python3 Tools/dev/check_tv_source.py
	Tools/dev/check_shared_imports.sh
	Tools/dev/doc_lint.sh
	python3 Tools/contract/gen_kotlin.py --check
	python3 Tools/contract/gen_csharp.py --check
	@echo "gates OK"

# 提交前：门禁 + Mac 能编译 + 三组共享层断言。
verify: gates
	swift build --product Luma
	swift run LumaCoreChecks
	swift run LumaContentChecks
	swift run LumaDataChecks
	@echo "verify OK（未含 Android / iOS 编译，发版前跑 make verify-full）"

# 发版前：再加四端编译 + Android 单元测试。
verify-full: verify android android-test ios
	@echo "verify-full OK"

version-check:
	python3 Tools/release/version.py check

bump:
	@test -n "$(VERSION)" || { echo "用法：make bump VERSION=2.4.0"; exit 1; }
	python3 Tools/release/version.py bump --version $(VERSION)
	@echo "记得补 CHANGELOG.md 的「## $(VERSION)」小节，再跑 make verify"

# ---------- 构建 ----------

build-all: mac-build ios android-release windows
	@echo "构建完成；iOS 分发包再跑 make ios-ipa，然后 make release 归档"

mac-build:
	PACKAGE=1 ./build.sh

mac-run:
	./build.sh preview

# 直播字幕内核检查：分词与译文对拍 OPUS-MT 参考实现。
# 模型按需下载（不入库），没下载时整组自动跳过；目录可用 LUMA_LIVE_SUBTITLE_MODELS 覆盖。
# onnxruntime 的 dylib 也不入库：缺了就按 build.sh 的地址现下，运行时靠 dlopen 找。
live-subtitle-check:
	@ORT="$(ROOT)/Vendor/onnxruntime/lib/libonnxruntime.1.20.1.dylib"; \
	if [ ! -f "$$ORT" ]; then \
		mkdir -p "$(ROOT)/Vendor/onnxruntime/lib"; \
		curl -fsSL --retry 2 --max-time 600 -o /tmp/ort.tgz \
			"https://gh-proxy.com/https://github.com/microsoft/onnxruntime/releases/download/v1.20.1/onnxruntime-osx-universal2-1.20.1.tgz"; \
		tar -xzf /tmp/ort.tgz -C /tmp onnxruntime-osx-universal2-1.20.1/lib/libonnxruntime.1.20.1.dylib; \
		cp /tmp/onnxruntime-osx-universal2-1.20.1/lib/libonnxruntime.1.20.1.dylib "$$ORT"; \
		xcrun strip -x "$$ORT" || true; \
	fi; \
	LUMA_ONNXRUNTIME="$$ORT" \
	LUMA_LIVE_SUBTITLE_MODELS=$${LUMA_LIVE_SUBTITLE_MODELS:-$(ROOT)/Resources/Models/LiveSubtitle/opus-mt-en-zh} \
		swift run LiveSubtitleChecks

android:
	cd $(ANDROID) && ./gradlew :mobile:assembleDebug :tv:assembleDebug --console=plain

# 分发给别人装的是 release 包：两端都要求能直接安装（签名口径见 docs/release/distribution.md）。
android-release:
	cd $(ANDROID) && ./gradlew :mobile:assembleRelease :tv:assembleRelease --console=plain

# :core 的纯 Kotlin 单测（地区归一 / 能力表），不依赖设备。
android-test:
	cd $(ANDROID) && ./gradlew :core:test --console=plain

ios-project:
	cd Apps && $(XCODEGEN) generate --spec project.yml

ios: ios-project
	@xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile \
		-destination "id=$$(Tools/dev/sim.sh '$(SIM_PHONE)' $(SIM_OS))" -quiet build
	@xcodebuild -project Apps/Luma.xcodeproj -scheme LumaPad \
		-destination "id=$$(Tools/dev/sim.sh '$(SIM_PAD)' $(SIM_PAD_OS))" -quiet build

# 出未签名 ipa：iPhone / iPad 各一份。没有付费开发者账号时，让对方用 Sideloadly /
# AltStore 以他自己的免费 Apple ID 重签安装（7 天到期重签一次）。这里不做任何签名，
# 避免半签名的包到了对方机器上装不上。正式内测请走 TestFlight（见 docs/release/distribution.md）。
ios-ipa: ios-project
	rm -rf $(IPA_DIR)
	Tools/release/make_ipa.sh LumaMobile iPhone $(IPA_DIR)
	Tools/release/make_ipa.sh LumaPad iPad $(IPA_DIR)

# 装进模拟器并直接打开，方便肉眼验收。
ios-run: ios-project
	@UDID="$$(Tools/dev/sim.sh '$(SIM_PHONE)' $(SIM_OS))"; \
	xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile \
		-destination "id=$$UDID" -quiet build; \
	xcrun simctl boot "$$UDID" >/dev/null 2>&1 || true; \
	open -a "/Applications/Xcode.app/Contents/Applications/DeviceHub.app" 2>/dev/null || open -a Simulator || true; \
	xcrun simctl install "$$UDID" "$$(find $$HOME/Library/Developer/Xcode/DerivedData/Luma-*/Build/Products/Debug-iphonesimulator -maxdepth 1 -name LumaMobile.app | head -1)"; \
	xcrun simctl launch "$$UDID" ai.luma.LumaMobile

# Windows 产物是「主机命令行」（Luma.Windows.Checks 里的 serve / self），没有图形客户端。
# 纯 net9.0，Mac 上也能 publish；ARM64 必须显式指定 RID。
windows:
	$(DOTNET) publish Luma.Windows/Luma.Windows.Checks/Luma.Windows.Checks.csproj \
		-c Release -r win-arm64 --self-contained false -o $(WINDOWS_DIR)
	rm -f build/Luma-$(VERSION)-windows-arm64.zip
	ditto -c -k --sequesterRsrc --keepParent $(WINDOWS_DIR) build/Luma-$(VERSION)-windows-arm64.zip
	@echo "已生成 build/Luma-$(VERSION)-windows-arm64.zip（解压后 Luma.Windows.Checks.exe serve <图库目录>）"

# ---------- 发版 ----------

# 产物由 build-all / ios-ipa 先产出；这里只做收集、统一命名与校验和。
# WINDOWS=/path/to/xxx.zip 可把 VM 里的产物一起归档。
release:
	@$(MAKE) version-check
	python3 Tools/release/package.py --version $(VERSION) \
		$(if $(WINDOWS),--windows '$(WINDOWS)',) $(if $(ALLOW_MISSING),--allow-missing,)

dist:
	@ls -la dist/$(VERSION) 2>/dev/null || echo "还没有 dist/$(VERSION)：先跑 make release"

clean-dist:
	rm -rf dist

# ---------- 联调与冒烟 ----------

host-dev:
	swift run LumaHostDev --library "$(HOST_LIB)" --port $(HOST_PORT)

testkit:
	python3 Tools/testkit/testkit.py regression

smoke-api:
	PORT=$(HOST_PORT) Tools/dev/smoke_api.sh "$(HOST_LIB)"

smoke-android:
	Tools/dev/smoke_android.sh

smoke-android-tv:
	Tools/dev/smoke_android_tv.sh

smoke-ios:
	Tools/dev/smoke_ios.sh "$(HOST_LIB)"

# 四端冒烟按「便宜的在前」串行：接口 → 手机 → TV → iOS（起模拟器最慢）。
smoke-all: smoke-api smoke-android smoke-android-tv smoke-ios
	@echo "smoke-all OK"