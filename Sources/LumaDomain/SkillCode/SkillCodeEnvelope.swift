import Foundation
import CryptoKit

// MARK: - 技能码信封
//
// 交换链路：
//   服务端（发码方）持有源配置明文 → 客户端 resolve 时带上设备公钥
//   → 服务端用「临时密钥 + 设备公钥」做 ECDH，派生出包裹密钥
//   → 用随机内容密钥 AES-256-GCM 加密源配置，再用包裹密钥加密内容密钥
//   → 客户端用设备私钥解出内容密钥，再解源配置
//
// 布局（base64 之前）：
//   version(1) | ephemeralPub(65) | wrapNonce(12) | wrappedCK(32) | wrapTag(16)
//   | payloadNonce(12) | payloadCiphertext(n) | payloadTag(16)

public enum SkillCodeEnvelopeError: Error, Equatable {
    /// 设备公钥不是合法的 65 字节 X9.63 P-256 公钥。
    case invalidDevicePublicKey
    case unsupportedVersion
    case truncated
    /// 解包或解密失败：换设备、被篡改、或不是给这台设备的信封。
    case authenticationFailed
}

public enum SkillCodeEnvelope {

    static let version: UInt8 = 1
    static let publicKeyLength = 65
    static let nonceLength = 12
    static let wrapKeyLength = 32
    static let tagLength = 16
    /// 固定头部长度：version + 临时公钥 + 包裹 nonce + 包裹密文 + 包裹标签 + 载荷 nonce。
    static let headerLength = 1 + publicKeyLength + nonceLength + wrapKeyLength + tagLength + nonceLength

    static let wrapInfo = Data("LumaSkillCode/v1/wrap".utf8)

    /// 客户端首次连接时生成设备密钥对；私钥存 Keychain（iOS/macOS）、Keystore（Android）、DPAPI（Windows）。
    public static func makeDeviceKeyPair() -> (privateKey: P256.KeyAgreement.PrivateKey,
                                               publicKeyBase64: String) {
        let key = P256.KeyAgreement.PrivateKey()
        return (key, key.publicKey.x963Representation.base64EncodedString())
    }

    /// 服务端：把源配置封成只有指定设备能解开的信封。
    public static func seal(_ configs: [SkillSourceConfig],
                            devicePublicKeyBase64: String) throws -> String {
        guard let keyData = Data(base64Encoded: devicePublicKeyBase64),
              keyData.count == publicKeyLength,
              let devicePublicKey = try? P256.KeyAgreement.PublicKey(x963Representation: keyData)
        else {
            throw SkillCodeEnvelopeError.invalidDevicePublicKey
        }

        let ephemeralKey = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeralKey.sharedSecretFromKeyAgreement(with: devicePublicKey)

        let contentKey = SymmetricKey(size: .bits256)
        let wrapNonce = AES.GCM.Nonce()
        let wrapKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self,
                                                     salt: Data(wrapNonce),
                                                     sharedInfo: wrapInfo,
                                                     outputByteCount: wrapKeyLength)
        let wrappedKey = try AES.GCM.seal(contentKey.withUnsafeBytes { Data($0) },
                                          using: wrapKey,
                                          nonce: wrapNonce)

        let payload = try JSONEncoder().encode(configs)
        let payloadNonce = AES.GCM.Nonce()
        let sealedPayload = try AES.GCM.seal(payload, using: contentKey, nonce: payloadNonce)

        var out = Data()
        out.append(version)
        out.append(ephemeralKey.publicKey.x963Representation)
        out.append(Data(wrapNonce))
        out.append(wrappedKey.ciphertext)
        out.append(wrappedKey.tag)
        out.append(Data(payloadNonce))
        out.append(sealedPayload.ciphertext)
        out.append(sealedPayload.tag)
        return out.base64EncodedString()
    }

    /// 客户端：用设备私钥解出源配置。换设备必然失败。
    public static func unseal(_ sealedPayload: String,
                              devicePrivateKey: P256.KeyAgreement.PrivateKey) throws -> [SkillSourceConfig] {
        guard let data = Data(base64Encoded: sealedPayload), data.count > headerLength else {
            throw SkillCodeEnvelopeError.truncated
        }
        var offset = 0
        func take(_ count: Int) throws -> Data {
            guard offset + count <= data.count else { throw SkillCodeEnvelopeError.truncated }
            let slice = data.subdata(in: offset..<(offset + count))
            offset += count
            return slice
        }

        guard try take(1).first == version else {
            throw SkillCodeEnvelopeError.unsupportedVersion
        }
        let ephemeralKeyData = try take(publicKeyLength)
        let wrapNonceData = try take(nonceLength)
        let wrappedCiphertext = try take(wrapKeyLength)
        let wrappedTag = try take(tagLength)
        let payloadNonceData = try take(nonceLength)

        let remaining = data.count - offset
        guard remaining > tagLength else { throw SkillCodeEnvelopeError.truncated }
        let payloadCiphertext = try take(remaining - tagLength)
        let payloadTag = try take(tagLength)

        guard let ephemeralPublicKey = try? P256.KeyAgreement.PublicKey(x963Representation: ephemeralKeyData)
        else {
            throw SkillCodeEnvelopeError.authenticationFailed
        }

        do {
            let shared = try devicePrivateKey.sharedSecretFromKeyAgreement(with: ephemeralPublicKey)
            let wrapKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self,
                                                         salt: wrapNonceData,
                                                         sharedInfo: wrapInfo,
                                                         outputByteCount: wrapKeyLength)
            let wrappedBox = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: wrapNonceData),
                                                   ciphertext: wrappedCiphertext,
                                                   tag: wrappedTag)
            let contentKeyData = try AES.GCM.open(wrappedBox, using: wrapKey)

            let payloadBox = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: payloadNonceData),
                                                   ciphertext: payloadCiphertext,
                                                   tag: payloadTag)
            let plaintext = try AES.GCM.open(payloadBox, using: SymmetricKey(data: contentKeyData))
            return try JSONDecoder().decode([SkillSourceConfig].self, from: plaintext)
        } catch {
            throw SkillCodeEnvelopeError.authenticationFailed
        }
    }
}