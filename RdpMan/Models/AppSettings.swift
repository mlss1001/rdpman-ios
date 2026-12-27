import Foundation
import CoreGraphics

enum ResolutionMode: String, Codable, CaseIterable, Identifiable {
    case adaptive
    case fixed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adaptive: return "自适应设备屏幕"
        case .fixed: return "固定分辨率"
        }
    }
}

/// 全局连接选项，对应 Windows 版的 `GlobalOptions`。
struct AppSettings: Codable, Equatable {
    var useWAN: Bool = false
    var resolutionMode: ResolutionMode = .adaptive
    var width: Int = 1280
    var height: Int = 720
    var colorDepth: Int = 32
    var autoReconnect: Bool = true
    var sendWinKeys: Bool = true
    var pinConnectionBar: Bool = true
    var touchpadMode: Bool = false

    /// 远程桌面分辨率：自适应模式按设备屏幕像素尺寸取偶数并限制在 800..2560 之间。
    func desktopSize(screenPixelSize: CGSize) -> (width: Int, height: Int) {
        switch resolutionMode {
        case .fixed:
            return (even(settingsClamp(width)), even(settingsClamp(height)))
        case .adaptive:
            let w = Int(screenPixelSize.width.rounded())
            let h = Int(screenPixelSize.height.rounded())
            return (even(settingsClamp(w)), even(settingsClamp(h)))
        }
    }

    private func settingsClamp(_ v: Int) -> Int {
        min(max(v, 800), 2560)
    }

    private func even(_ v: Int) -> Int {
        v % 2 == 0 ? v : v + 1
    }
}

/// 落盘文档：服务器列表 + 全局设置，整份用 AES-256-GCM 加密。
struct ServerDocument: Codable, Equatable {
    var version: Int = 1
    var servers: [ServerItem] = []
    var settings: AppSettings = AppSettings()
}
