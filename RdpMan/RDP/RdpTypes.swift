import Foundation

struct RdpConfig: Equatable {
    var host: String
    var port: Int = 3389
    var username: String = ""
    var password: String = ""
    var domain: String = ""
    var width: Int = 1280
    var height: Int = 720
    var colorDepth: Int = 32
    var sendWinKeys: Bool = true
    var autoReconnect: Bool = true
    var ignoreCertificate: Bool = true
}

enum RdpState: Equatable {
    case idle
    case connecting
    case connected
    case reconnecting
    case disconnected(String?)
    case failed(String)
}

/// 从内核拿到的画面更新。`pixels` 是整帧 BGRA（每像素 4 字节，行跨度 `stride`），
/// 其中 (x, y, w, h) 是本次脏区域。
struct RdpFrameUpdate {
    let pixels: Data
    let width: Int
    let height: Int
    let stride: Int
    let x: Int
    let y: Int
    let w: Int
    let h: Int
}

/// RDP 内核统一接口。真实内核是 FreeRDP（见 `FreeRDPEngine`）；
/// 没链接 FreeRDP 时用 `MockRdpEngine` 顶替，界面和其他功能照常可用。
protocol RdpEngine: AnyObject {
    var onState: ((RdpState) -> Void)? { get set }
    var onFrame: ((RdpFrameUpdate) -> Void)? { get set }
    var onResize: ((Int, Int) -> Void)? { get set }

    func connect(_ config: RdpConfig)
    func disconnect()

    func sendKey(scancode: UInt16, extended: Bool, down: Bool)
    func sendUnicode(_ code: UInt16, down: Bool)

    func pointerMove(x: Int, y: Int)
    func pointerButton(x: Int, y: Int, button: RdpMouseButton, down: Bool)
    func pointerWheel(x: Int, y: Int, delta: Int)

    func sendCtrlAltDel()
}

enum RdpMouseButton {
    case left, right, middle
}

enum RdpEngineFactory {
    static var isMock: Bool {
        #if RDPMAN_USE_FREERDP
        return false
        #else
        return true
        #endif
    }

    static var engineName: String {
        isMock ? "模拟内核（未链接 FreeRDP）" : "FreeRDP"
    }

    static func make() -> RdpEngine {
        #if RDPMAN_USE_FREERDP
        return FreeRDPEngine()
        #else
        return MockRdpEngine()
        #endif
    }
}
