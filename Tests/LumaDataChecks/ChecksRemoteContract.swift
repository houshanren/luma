import Foundation
import LumaDomain
import TestSupport

/// 远程契约检查：技能码规则、Codable 往返与字段名稳定性。
/// Kotlin DTO 由 `Tools/contract/gen_kotlin.py` 从同一份 Swift 定义生成，
/// 这里的 JSON key 断言就是两端不漂移的护栏。
func runRemoteContractChecks() {
    expectEqual(SkillCodeRules.normalize("80427") ?? "", "80427", "5 位数字技能码合法")
    expectEqual(SkillCodeRules.normalize(" 80427 ") ?? "", "80427", "首尾空白被裁掉")
    expect(SkillCodeRules.normalize("10000") != nil, "下界 10000 合法")
    expect(SkillCodeRules.normalize("99999") != nil, "上界 99999 合法")
    expect(SkillCodeRules.normalize("08042") == nil, "首位为 0 非法")
    expect(SkillCodeRules.normalize("8042") == nil, "4 位非法")
    expect(SkillCodeRules.normalize("804277") == nil, "6 位非法")
    expect(SkillCodeRules.normalize("8042a") == nil, "含字母非法")
    expect(SkillCodeRules.normalize("") == nil, "空串非法")
    expect(SkillCodeRules.isValid("80427"), "isValid 与 normalize 同口径")

    let response = SkillCodeResolveResponse(
        codeID: "code-1",
        expiresAtEpoch: 1_767_225_600,
        sealedPayload: "BASE64-ENVELOPE",
        sources: [
            SkillSourcePreview(id: "src-1", kind: .cinema, name: "客厅 Emby", region: "CN", detail: "4K"),
            SkillSourcePreview(id: "src-2", kind: .television, name: "央视 + 卫视", region: nil, detail: nil)
        ]
    )
    do {
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(SkillCodeResolveResponse.self, from: data)
        expectEqual(decoded, response, "技能码兑换响应可往返编解码")
    } catch {
        expect(false, "技能码兑换响应编解码失败：\(error)")
    }

    let json = """
    {"codeID":"c1","expiresAtEpoch":1767225600,"sealedPayload":"x",\
    "sources":[{"id":"s1","kind":"television","name":"央视","region":null,"detail":null}]}
    """
    do {
        let decoded = try JSONDecoder().decode(SkillCodeResolveResponse.self, from: Data(json.utf8))
        expectEqual(decoded.sources.first?.kind ?? .cinema, .television, "wire 枚举按 rawValue 解码")
        expect(decoded.sources.first?.region == nil, "显式 null 解码为 nil")
    } catch {
        expect(false, "技能码响应按 wire 字段名解码失败：\(error)")
    }

    expectEqual(SkillCodeFailureCode.rateLimited.rawValue, "rateLimited",
                "失败码 rawValue 与生成物一致")
    expectEqual(SkillCodeApplyResponse(addedCinema: 1, addedCatalog: 0,
                                       addedTelevision: 2, skipped: 0).addedTelevision, 2,
                "应用结果按三类源分别计数")

    // 落库请求：主机拿不到密文，必须带客户端解密后的完整源配置
    let configs = [
        SkillSourceConfig(id: "src-1",
                          kind: .cinema,
                          name: "客厅 Emby",
                          region: "CN",
                          provider: "maccms",
                          baseURL: "https://a.example",
                          apiBase: "https://a.example/api.php/provide/vod/",
                          userAgent: "Luma/1.0"),
        SkillSourceConfig(id: "src-2",
                          kind: .television,
                          name: "央视 + 卫视",
                          region: "CN",
                          playlistURL: "https://b.example/list.m3u",
                          epgURL: "https://b.example/epg.xml")
    ]
    let apply = SkillCodeApplyRequest(codeID: "code-1", deviceID: "device-a", sources: configs)
    do {
        let data = try JSONEncoder().encode(apply)
        let decoded = try JSONDecoder().decode(SkillCodeApplyRequest.self, from: data)
        expectEqual(decoded, apply, "落库请求携带解密后的源配置可往返")
        let text = String(decoding: data, as: UTF8.self)
        expect(text.contains("\"provider\""), "落库请求保留 provider")
        expect(text.contains("\"playlistURL\""), "落库请求保留 playlistURL")
        expect(!text.contains("\"selectedSourceIDs\""), "落库请求不再只传 id")
    } catch {
        expect(false, "落库请求编解码失败：\(error)")
    }
    expectEqual(configs[0].provider ?? "", "maccms", "影院源带站点提供方")
    expectEqual(configs[1].playlistURL ?? "", "https://b.example/list.m3u", "电视源带播放列表地址")
}