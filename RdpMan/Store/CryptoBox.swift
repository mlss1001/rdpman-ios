import Foundation
import CryptoKit
import CommonCrypto

/// 本地存储的加密封装：
///   文件 = "RDPMIOS1"(8) + version(1) + keyMode(1)
///          + [keyMode == 1(启动密码): saltLen(1)=16 + salt(16) + iterations(4, 大端)]
///          + AES-256-GCM 密文（nonce 12 + ciphertext + tag 16，CryptoKit combined 格式）
///
/// 与 Windows 版同一思路：整份列表 AES-256-GCM 加密；数据密钥默认放在 iOS Keychain
/// （设备专属、首次解锁后可访问），设置启动密码后改为 PBKDF2-SHA256(300000) 派生。
enum KeyMode: UInt8 {
    case keychain = 0
    case password = 1
}

enum StoreError: LocalizedError {
    case cryptoFailed
    case invalidFile
    case wrongPassword
    case keychainFailed
    case ioFailed(String)

    var errorDescription: String? {
        switch self {
        case .cryptoFailed: return "加解密失败"
        case .invalidFile: return "数据文件格式不正确"
        case .wrongPassword: return "启动密码不正确"
        case .keychainFailed: return "无法访问系统钥匙串"
        case .ioFailed(let m): return "读写数据文件失败：\(m)"
        }
    }
}

struct StoreFile {
    var mode: KeyMode
    var salt: Data?
    var iterations: UInt32?
    var sealed: Data
}

enum CryptoBox {
    static let magic: [UInt8] = Array("RDPMIOS1".utf8)
    static let formatVersion: UInt8 = 1
    static let defaultIterations: UInt32 = 300_000
    static let keyLength = 32
    static let saltLength = 16

    static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { ptr -> OSStatus in
            guard let base = ptr.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        if status != errSecSuccess || data.count != count {
            return Data((0..<count).map { _ in UInt8.random(in: 0...255) })
        }
        return data
    }

    static func deriveKey(password: String, salt: Data, iterations: UInt32) -> Data? {
        let pwBytes = Array(password.utf8).map { Int8(bitPattern: $0) }
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let status: Int32 = pwBytes.withUnsafeBufferPointer { pwPtr in
            saltBytes.withUnsafeBufferPointer { saltPtr in
                derived.withUnsafeMutableBufferPointer { outPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwPtr.baseAddress,
                        pwBytes.count,
                        saltPtr.baseAddress,
                        saltBytes.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        outPtr.baseAddress,
                        keyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(derived)
    }

    static func seal(_ plaintext: Data, key: Data) throws -> Data {
        guard key.count == keyLength else { throw StoreError.cryptoFailed }
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key))
        guard let combined = box.combined else { throw StoreError.cryptoFailed }
        return combined
    }

    static func open(_ combined: Data, key: Data) throws -> Data {
        guard key.count == keyLength else { throw StoreError.cryptoFailed }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: SymmetricKey(data: key))
        } catch {
            throw StoreError.cryptoFailed
        }
    }

    static func encode(_ file: StoreFile) -> Data {
        var out = Data()
        out.append(contentsOf: magic)
        out.append(formatVersion)
        out.append(file.mode.rawValue)
        if file.mode == .password {
            let salt = file.salt ?? Data()
            let iters = file.iterations ?? defaultIterations
            out.append(UInt8(salt.count))
            out.append(salt)
            var be = iters.bigEndian
            withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
        }
        out.append(file.sealed)
        return out
    }

    static func decode(_ data: Data) -> StoreFile? {
        let bytes = [UInt8](data)
        guard bytes.count > magic.count + 2 else { return nil }
        guard Array(bytes[0..<magic.count]) == magic else { return nil }
        guard bytes[magic.count] == formatVersion else { return nil }
        guard let mode = KeyMode(rawValue: bytes[magic.count + 1]) else { return nil }
        var offset = magic.count + 2
        var salt: Data?
        var iterations: UInt32?
        if mode == .password {
            guard offset < bytes.count else { return nil }
            let saltLen = Int(bytes[offset]); offset += 1
            guard saltLen > 0, offset + saltLen + 4 <= bytes.count else { return nil }
            salt = Data(bytes[offset..<(offset + saltLen)])
            offset += saltLen
            var iters: UInt32 = 0
            for i in 0..<4 {
                iters = (iters << 8) | UInt32(bytes[offset + i])
            }
            iterations = iters
            offset += 4
        }
        let sealed = Data(bytes[offset...])
        guard sealed.count >= 28 else { return nil }
        return StoreFile(mode: mode, salt: salt, iterations: iterations, sealed: sealed)
    }
}
