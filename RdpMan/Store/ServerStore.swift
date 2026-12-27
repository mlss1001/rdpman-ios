import Foundation
import SwiftUI

/// 服务器列表 + 全局设置的加密存储。
@MainActor
final class ServerStore: ObservableObject {
    @Published var servers: [ServerItem] = []
    @Published var settings: AppSettings = AppSettings()
    @Published var isLocked: Bool = false
    @Published var keyMode: KeyMode = .keychain
    @Published var lastError: String?

    let fileURL: URL

    private var dataKey: Data?
    private var salt: Data?
    private var iterations: UInt32 = CryptoBox.defaultIterations

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? ServerStore.defaultFileURL()
        loadInitial()
    }

    nonisolated static func defaultFileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("RdpMan", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("RdpMan.dat")
    }

    // MARK: - 载入 / 保存

    private func loadInitial() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            dataKey = KeychainKey.loadOrCreate()
            keyMode = .keychain
            saveToDisk()
            return
        }
        do {
            let raw = try Data(contentsOf: fileURL)
            guard let file = CryptoBox.decode(raw) else { throw StoreError.invalidFile }
            keyMode = file.mode
            salt = file.salt
            iterations = file.iterations ?? CryptoBox.defaultIterations
            if file.mode == .keychain {
                let key = KeychainKey.loadOrCreate()
                dataKey = key
                let plain = try CryptoBox.open(file.sealed, key: key)
                let doc = try JSONDecoder().decode(ServerDocument.self, from: plain)
                servers = doc.servers
                settings = doc.settings
                isLocked = false
            } else {
                dataKey = nil
                isLocked = true
            }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            isLocked = keyMode == .password
        }
    }

    func unlock(password: String) throws {
        let raw = try Data(contentsOf: fileURL)
        guard let file = CryptoBox.decode(raw), file.mode == .password,
              let salt = file.salt else {
            throw StoreError.invalidFile
        }
        guard let key = CryptoBox.deriveKey(password: password, salt: salt, iterations: file.iterations ?? CryptoBox.defaultIterations) else {
            throw StoreError.cryptoFailed
        }
        do {
            let plain = try CryptoBox.open(file.sealed, key: key)
            let doc = try JSONDecoder().decode(ServerDocument.self, from: plain)
            self.dataKey = key
            self.salt = salt
            self.iterations = file.iterations ?? CryptoBox.defaultIterations
            self.servers = doc.servers
            self.settings = doc.settings
            self.isLocked = false
            self.lastError = nil
        } catch {
            throw StoreError.wrongPassword
        }
    }

    func lock() {
        if keyMode == .password {
            dataKey = nil
            servers = []
            isLocked = true
        }
    }

    func saveToDisk() {
        guard let key = dataKey else { return }
        do {
            let doc = ServerDocument(servers: servers, settings: settings)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let plain = try encoder.encode(doc)
            let sealed = try CryptoBox.seal(plain, key: key)
            let file = StoreFile(mode: keyMode, salt: salt, iterations: iterations, sealed: sealed)
            let data = CryptoBox.encode(file)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? "保存失败：\(error)"
        }
    }

    // MARK: - 启动密码

    func verifyPassword(_ password: String) -> Bool {
        guard keyMode == .password, let salt = salt,
              let key = CryptoBox.deriveKey(password: password, salt: salt, iterations: iterations),
              let raw = try? Data(contentsOf: fileURL),
              let file = CryptoBox.decode(raw),
              let plain = try? CryptoBox.open(file.sealed, key: key),
              (try? JSONDecoder().decode(ServerDocument.self, from: plain)) != nil else {
            return false
        }
        return true
    }

    /// 设置 / 修改 / 取消启动密码。新密码留空 = 改回 Keychain 免密。
    func setMasterPassword(_ newPassword: String) throws {
        if newPassword.isEmpty {
            keyMode = .keychain
            salt = nil
            iterations = CryptoBox.defaultIterations
            dataKey = KeychainKey.loadOrCreate()
        } else {
            let newSalt = CryptoBox.randomBytes(CryptoBox.saltLength)
            guard let key = CryptoBox.deriveKey(password: newPassword, salt: newSalt, iterations: CryptoBox.defaultIterations) else {
                throw StoreError.cryptoFailed
            }
            keyMode = .password
            salt = newSalt
            iterations = CryptoBox.defaultIterations
            dataKey = key
        }
        saveToDisk()
    }

    func changeMasterPassword(oldPassword: String, newPassword: String) throws {
        if keyMode == .password {
            guard verifyPassword(oldPassword) else { throw StoreError.wrongPassword }
        }
        try setMasterPassword(newPassword)
    }

    // MARK: - 增删改

    @discardableResult
    func add(_ item: ServerItem) -> UUID {
        var copy = item
        if servers.contains(where: { $0.id == copy.id }) { copy.id = UUID() }
        servers.append(copy)
        saveToDisk()
        return copy.id
    }

    func update(_ item: ServerItem) {
        guard let idx = servers.firstIndex(where: { $0.id == item.id }) else { return }
        servers[idx] = item
        saveToDisk()
    }

    func delete(ids: Set<UUID>) {
        servers.removeAll { ids.contains($0.id) }
        saveToDisk()
    }

    func move(from source: IndexSet, to destination: Int) {
        servers.move(fromOffsets: source, toOffset: destination)
        saveToDisk()
    }

    func updateSettings(_ newSettings: AppSettings) {
        settings = newSettings
        saveToDisk()
    }

    func importIni(items: [ServerItem]) -> Int {
        guard !items.isEmpty else { return 0 }
        servers.append(contentsOf: items)
        saveToDisk()
        return items.count
    }

    // MARK: - 到期

    func expiringServers(today: Date = Date()) -> [ServerItem] {
        servers.filter { item in
            guard let days = ExpireDate.daysLeft(item.expire, today: today) else { return false }
            return days <= 3
        }
    }

    /// 「我已续费」：已过期的从今天起算 +1 个月，未过期的按自身日期 +1 个月。
    func renew(ids: Set<UUID>, today: Date = Date()) {
        for i in servers.indices where ids.contains(servers[i].id) {
            servers[i].expire = ExpireDate.renew(base: servers[i].expire, today: today)
        }
        saveToDisk()
    }
}
