import Foundation
import CryptoKit
import LumaDomain
import TestSupport

/// 技能码服务端链路检查：签发 → 兑换 → 解封 → 落库，以及绑定 / 一次性 / 过期 / 撤销 / 限流。
func runSkillCodeFlowChecks() {
    let nowEpoch = 1_767_225_600
    let configs = [
        SkillSourceConfig(id: "src-cinema",
                          kind: .cinema,
                          name: "客厅 Emby",
                          region: "CN",
                          provider: "maccms",
                          baseURL: "https://secret-a.example",
                          apiBase: "https://secret-a.example/api.php/provide/vod/"),
        SkillSourceConfig(id: "src-tv",
                          kind: .television,
                          name: "央视 + 卫视",
                          region: "CN",
                          playlistURL: "https://secret-b.example/list.m3u")
    ]
    let deviceA = SkillCodeEnvelope.makeDeviceKeyPair()

    // 1. 全链路：签发 → 兑换 → 解封 → 落库
    do {
        let store = SkillCodeStore(now: { nowEpoch }, makeCode: { "80427" })
        let issued = try store.issue(sources: configs)
        expectEqual(issued.code, "80427", "签发得到 5 位码")
        expect(issued.previews.allSatisfy { !($0.detail ?? "").contains("http") },
               "预览不含地址")

        let resolved = try store.resolve(code: issued.code,
                                         deviceID: "device-a",
                                         devicePublicKey: deviceA.publicKeyBase64)
        let opened = try SkillCodeEnvelope.unseal(resolved.sealedPayload,
                                                  devicePrivateKey: deviceA.privateKey)
        expectEqual(opened.count, 2, "解出两条源")
        expectEqual(opened[0].baseURL ?? "", "https://secret-a.example", "影院源地址还原")
        expectEqual(opened[1].playlistURL ?? "", "https://secret-b.example/list.m3u", "电视源地址还原")
        expectEqual(opened[0].provider ?? "", "maccms", "影院源保留提供方")

        var installed: [String] = []
        let applied = try store.consume(codeID: resolved.codeID,
                                        deviceID: "device-a",
                                        sources: opened) { config in
            installed.append(config.id)
            return config.id != "src-tv"   // 模拟电视源已存在
        }
        expectEqual(installed.count, 2, "两条源都交给安装器")
        expectEqual(applied.addedCinema, 1, "影院新增一条")
        expectEqual(applied.addedTelevision, 0, "被跳过的源不计数")
        expectEqual(applied.skipped, 1, "已存在的源被跳过")
        expectEqual(store.history(deviceID: "device-a").count, 1, "使用记录落一条")

        do {
            _ = try store.resolve(code: issued.code,
                                  deviceID: "device-a",
                                  devicePublicKey: deviceA.publicKeyBase64)
            expect(false, "一次性码不能被二次兑换")
        } catch let error as SkillCodeError {
            expectEqual(error.failure.code, .alreadyUsed, "二次兑换报 alreadyUsed")
        }
    } catch {
        expect(false, "技能码全链路失败：\(error)")
    }

    // 2. 换设备解不开信封
    do {
        let store = SkillCodeStore(now: { nowEpoch }, makeCode: { "80428" })
        let issued = try store.issue(sources: configs)
        let resolved = try store.resolve(code: issued.code,
                                         deviceID: "device-a",
                                         devicePublicKey: deviceA.publicKeyBase64)
        let deviceB = SkillCodeEnvelope.makeDeviceKeyPair()
        do {
            _ = try SkillCodeEnvelope.unseal(resolved.sealedPayload,
                                             devicePrivateKey: deviceB.privateKey)
            expect(false, "换设备应当解不开")
        } catch {
            expect(true, "换设备解不开信封")
        }
    } catch {
        expect(false, "换设备场景初始化失败：\(error)")
    }

    // 3. 设备绑定：第二次兑换来自别的设备
    do {
        let store = SkillCodeStore(now: { nowEpoch }, makeCode: { "80429" })
        let issued = try store.issue(sources: configs)
        _ = try store.resolve(code: issued.code,
                              deviceID: "device-a",
                              devicePublicKey: deviceA.publicKeyBase64)
        do {
            _ = try store.resolve(code: issued.code,
                                  deviceID: "device-c",
                                  devicePublicKey: deviceA.publicKeyBase64)
            expect(false, "换设备兑换应被拒绝")
        } catch let error as SkillCodeError {
            expectEqual(error.failure.code, .deviceMismatch, "换设备兑换报 deviceMismatch")
        }
    } catch {
        expect(false, "设备绑定场景初始化失败：\(error)")
    }

    // 4. 过期
    do {
        var clock = nowEpoch
        let store = SkillCodeStore(now: { clock }, makeCode: { "80430" })
        let issued = try store.issue(sources: configs, ttlSeconds: 60)
        clock += 61
        do {
            _ = try store.resolve(code: issued.code,
                                  deviceID: "device-a",
                                  devicePublicKey: deviceA.publicKeyBase64)
            expect(false, "过期码应被拒绝")
        } catch let error as SkillCodeError {
            expectEqual(error.failure.code, .expired, "过期码报 expired")
        }
    } catch {
        expect(false, "过期场景初始化失败：\(error)")
    }

    // 5. 撤销
    do {
        let store = SkillCodeStore(now: { nowEpoch }, makeCode: { "80431" })
        let issued = try store.issue(sources: configs)
        store.revoke(codeID: issued.codeID)
        do {
            _ = try store.resolve(code: issued.code,
                                  deviceID: "device-a",
                                  devicePublicKey: deviceA.publicKeyBase64)
            expect(false, "已撤销的码应被拒绝")
        } catch let error as SkillCodeError {
            expectEqual(error.failure.code, .expired, "撤销后报 expired")
        }
    } catch {
        expect(false, "撤销场景初始化失败：\(error)")
    }

    // 6. 连续失败后锁定
    do {
        let store = SkillCodeStore(now: { nowEpoch }, makeCode: { "80432" })
        for _ in 0..<5 {
            do {
                _ = try store.resolve(code: "99999",
                                      deviceID: "device-x",
                                      devicePublicKey: deviceA.publicKeyBase64)
            } catch {}
        }
        do {
            _ = try store.resolve(code: "99999",
                                  deviceID: "device-x",
                                  devicePublicKey: deviceA.publicKeyBase64)
            expect(false, "连续失败后应被锁定")
        } catch let error as SkillCodeError {
            expectEqual(error.failure.code, .rateLimited, "连续失败后报 rateLimited")
        } catch {
            expect(false, "连续失败场景抛出意外错误：\(error)")
        }
    }

    // 7. 格式错误不进入兑换
    do {
        let store = SkillCodeStore(now: { nowEpoch }, makeCode: { "80433" })
        do {
            _ = try store.resolve(code: "8042",
                                  deviceID: "device-z",
                                  devicePublicKey: deviceA.publicKeyBase64)
            expect(false, "4 位码应被拒绝")
        } catch let error as SkillCodeError {
            expectEqual(error.failure.code, .invalidFormat, "4 位码报 invalidFormat")
        } catch {
            expect(false, "格式错误场景抛出意外错误：\(error)")
        }
    }

    // 8. 落盘：主机重启后码仍然可兑换
    do {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-skillcode-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("codes.json")

        let issued = try SkillCodeStore(storageURL: file,
                                        now: { nowEpoch },
                                        makeCode: { "80434" }).issue(sources: configs)

        let reopened = SkillCodeStore(storageURL: file,
                                      now: { nowEpoch },
                                      makeCode: { "80435" })
        let resolved = try reopened.resolve(code: issued.code,
                                            deviceID: "device-a",
                                            devicePublicKey: deviceA.publicKeyBase64)
        let opened = try SkillCodeEnvelope.unseal(resolved.sealedPayload,
                                                  devicePrivateKey: deviceA.privateKey)
        expectEqual(opened.count, 2, "重开码表后仍能兑换")
        expect(FileManager.default.fileExists(atPath: file.path), "码表文件已落盘")
    } catch {
        expect(false, "持久化场景失败：\(error)")
    }
}