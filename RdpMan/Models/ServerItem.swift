import Foundation

/// 一条服务器记录，字段与 Windows 版 RdpMan 的 `ServerItem` 对应
/// （电信IP / 网通IP / 端口 / 帐号 / 密码 / 到期时间 / 备注）。
struct ServerItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var dxIP: String = ""
    var wtIP: String = ""
    var port: Int = 3389
    var username: String = ""
    var password: String = ""
    var expire: String = ""
    var note: String = ""
    var group: String = ""

    /// Windows 版里「默认线路」是全局选项，这里按同样的口径由外部传入。
    func host(useWAN: Bool) -> String {
        if useWAN {
            return wtIP.isEmpty ? dxIP : wtIP
        }
        return dxIP.isEmpty ? wtIP : dxIP
    }

    var hasHost: Bool {
        !dxIP.trimmingCharacters(in: .whitespaces).isEmpty
            || !wtIP.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var displayHost: String {
        let dx = dxIP.trimmingCharacters(in: .whitespaces)
        let wt = wtIP.trimmingCharacters(in: .whitespaces)
        if dx.isEmpty { return wt }
        if wt.isEmpty { return dx }
        return "\(dx) / \(wt)"
    }

    var normalizedPort: Int {
        if port <= 0 || port > 65535 { return 3389 }
        return port
    }
}
