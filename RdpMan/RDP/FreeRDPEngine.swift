#if RDPMAN_USE_FREERDP
import Foundation
import RdpBridge

/// 真实 RDP 内核：FreeRDP 3.x（通过 RdpBridge.xcframework 的 C 接口）。
/// 只有定义了编译条件 `RDPMAN_USE_FREERDP` 且链接了 RdpBridge.xcframework 时才会编入。
final class FreeRDPEngine: RdpEngine {
    var onState: ((RdpState) -> Void)?
    var onFrame: ((RdpFrameUpdate) -> Void)?
    var onResize: ((Int, Int) -> Void)?

    private var session: OpaquePointer?
    private let startQueue = DispatchQueue(label: "com.rdpman.freerdp.start", qos: .userInitiated)
    private var lastConfig: RdpConfig?

    init() {
        let user = Unmanaged.passUnretained(self).toOpaque()
        session = rdpm_session_create(
            { user, state, code in
                guard let user = user else { return }
                let engine = Unmanaged<FreeRDPEngine>.fromOpaque(user).takeUnretainedValue()
                engine.handleState(state, code)
            },
            { user, pixels, width, height, stride, x, y, w, h in
                guard let user = user, let pixels = pixels else { return }
                let engine = Unmanaged<FreeRDPEngine>.fromOpaque(user).takeUnretainedValue()
                let byteCount = Int(stride) * Int(height)
                guard byteCount > 0 else { return }
                let data = Data(bytes: pixels, count: byteCount)
                let update = RdpFrameUpdate(pixels: data,
                                            width: Int(width), height: Int(height), stride: Int(stride),
                                            x: Int(x), y: Int(y), w: Int(w), h: Int(h))
                engine.onFrame?(update)
            },
            { user, width, height in
                guard let user = user else { return }
                let engine = Unmanaged<FreeRDPEngine>.fromOpaque(user).takeUnretainedValue()
                engine.onResize?(Int(width), Int(height))
            },
            user
        )
    }

    deinit {
        if let session = session {
            rdpm_session_destroy(session)
        }
    }

    func connect(_ config: RdpConfig) {
        guard let session = session else {
            onState?(.failed("RDP 桥接未初始化"))
            return
        }
        lastConfig = config
        rdpm_session_stop(session)
        onState?(.connecting)
        startQueue.async { [weak self] in
            guard let self = self, let session = self.session else { return }
            let rc: Int32 = config.host.withCString { host in
                config.username.withCString { user in
                    config.password.withCString { pass in
                        config.domain.withCString { domain in
                            rdpm_session_start(session, host, Int32(config.port), user, pass, domain,
                                               Int32(config.width), Int32(config.height),
                                               Int32(config.colorDepth),
                                               config.autoReconnect ? 1 : 0,
                                               config.ignoreCertificate ? 1 : 0)
                        }
                    }
                }
            }
            if rc != 0 {
                self.onState?(.failed("无法启动 RDP 会话（本地错误 \(rc)）"))
            }
        }
    }

    func disconnect() {
        if let session = session {
            rdpm_session_stop(session)
        }
    }

    func sendKey(scancode: UInt16, extended: Bool, down: Bool) {
        guard let session = session else { return }
        _ = rdpm_session_send_key(session, scancode, extended ? 1 : 0, down ? 1 : 0)
    }

    func sendUnicode(_ code: UInt16, down: Bool) {
        guard let session = session else { return }
        _ = rdpm_session_send_unicode(session, code, down ? 1 : 0)
    }

    func pointerMove(x: Int, y: Int) {
        guard let session = session else { return }
        _ = rdpm_session_send_mouse_move(session, Int32(x), Int32(y))
    }

    func pointerButton(x: Int, y: Int, button: RdpMouseButton, down: Bool) {
        guard let session = session else { return }
        let code: Int32
        switch button {
        case .left: code = Int32(RDPM_BUTTON_LEFT)
        case .right: code = Int32(RDPM_BUTTON_RIGHT)
        case .middle: code = Int32(RDPM_BUTTON_MIDDLE)
        }
        _ = rdpm_session_send_mouse_button(session, Int32(x), Int32(y), code, down ? 1 : 0)
    }

    func pointerWheel(x: Int, y: Int, delta: Int) {
        guard let session = session else { return }
        _ = rdpm_session_send_mouse_wheel(session, Int32(x), Int32(y), Int32(delta))
    }

    func sendCtrlAltDel() {
        guard let session = session else { return }
        _ = rdpm_session_send_ctrl_alt_del(session)
    }

    private func handleState(_ state: Int32, _ code: Int32) {
        switch state {
        case 0:
            onState?(.connecting)
        case 1:
            onState?(.connected)
        case 2:
            onState?(.disconnected(nil))
        case 3:
            let hex = String(format: "0x%08X", UInt32(bitPattern: code))
            onState?(.failed("连接失败（FreeRDP 错误码 \(hex)）。请检查地址/端口/帐号密码，或服务器是否允许 NLA/TLS。"))
        case 4:
            onState?(.reconnecting)
        default:
            break
        }
    }
}
#endif
