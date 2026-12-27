import Foundation
import UIKit

/// 未链接 FreeRDP 时的占位内核：显示一块模拟的远程桌面，
/// 让服务器列表、存储、到期提醒、触控/键盘映射等逻辑在模拟器或真机上仍可跑通。
final class MockRdpEngine: RdpEngine {
    var onState: ((RdpState) -> Void)?
    var onFrame: ((RdpFrameUpdate) -> Void)?
    var onResize: ((Int, Int) -> Void)?

    private var width = 1280
    private var height = 720
    private var timer: Timer?
    private var buffer: [UInt8] = []
    private var lastAction = "等待输入"
    private var markerX = 60
    private var markerY = 60
    private var pressFlash = 0
    private var seq = 0

    func connect(_ config: RdpConfig) {
        disconnect()
        width = max(320, config.width)
        height = max(240, config.height)
        buffer = [UInt8](repeating: 0x20, count: width * height * 4)
        onState?(.connecting)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self else { return }
            self.render()
            self.onState?(.connected)
            self.timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.tick()
            }
        }
    }

    func disconnect() {
        timer?.invalidate()
        timer = nil
        onState?(.disconnected(nil))
    }

    func sendKey(scancode: UInt16, extended: Bool, down: Bool) {
        guard down else { return }
        note("键盘 扫描码 0x\(String(scancode, radix: 16))\(extended ? " (扩展)" : "")")
    }

    func sendUnicode(_ code: UInt16, down: Bool) {
        guard down, let scalar = UnicodeScalar(code) else { return }
        note("Unicode 输入 \(Character(String(scalar)))")
    }

    func pointerMove(x: Int, y: Int) {
        markerX = clamp(x, 0, width - 1)
        markerY = clamp(y, 0, height - 1)
        render()
    }

    func pointerButton(x: Int, y: Int, button: RdpMouseButton, down: Bool) {
        if down { pressFlash = 3 }
        let name: String
        switch button {
        case .left: name = "左键"
        case .right: name = "右键"
        case .middle: name = "中键"
        }
        note("鼠标\(name)\(down ? "按下" : "松开") (\(x), \(y))")
    }

    func pointerWheel(x: Int, y: Int, delta: Int) {
        note("滚轮 \(delta > 0 ? "上" : "下") (\(x), \(y))")
    }

    func sendCtrlAltDel() {
        note("Ctrl+Alt+Del")
    }

    private func tick() {
        seq += 1
        if pressFlash > 0 { pressFlash -= 1 }
        markerX = (markerX + 3) % max(1, width - 40)
        render()
    }

    private func note(_ text: String) {
        lastAction = text
        render()
    }

    private func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int {
        min(max(v, lo), hi)
    }

    private func render() {
        guard width > 0, height > 0 else { return }
        fillBackground()
        drawText("模拟远程桌面（未链接 FreeRDP）", x: 40, y: 40, scale: 3)
        drawText("在 Mac 上运行 scripts/build-freerdp-ios.sh 后重新构建即可接入真实 RDP", x: 40, y: 100, scale: 2)
        drawText("最近动作：\(lastAction)", x: 40, y: 150, scale: 2)
        drawText("指针：(\(markerX), \(markerY))  计时 \(seq)", x: 40, y: 200, scale: 2)
        drawRect(x: markerX, y: markerY, w: 24, h: 24, color: pressFlash > 0 ? (0xFF, 0x40, 0x40) : (0xFF, 0xD0, 0x40))

        let data = Data(buffer)
        onFrame?(RdpFrameUpdate(pixels: data, width: width, height: height, stride: width * 4,
                                x: 0, y: 0, w: width, h: height))
    }

    private func fillBackground() {
        let w = width, h = height
        for y in 0..<h {
            let t = Double(y) / Double(max(1, h - 1))
            let r = UInt8(20 + 20 * t)
            let g = UInt8(40 + 40 * t)
            let b = UInt8(80 + 60 * t)
            for x in 0..<w {
                let i = (y * w + x) * 4
                buffer[i] = b
                buffer[i + 1] = g
                buffer[i + 2] = r
                buffer[i + 3] = 0xFF
            }
        }
    }

    private func drawRect(x: Int, y: Int, w: Int, h: Int, color: (UInt8, UInt8, UInt8)) {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(width, x + w), y1 = min(height, y + h)
        guard x1 > x0, y1 > y0 else { return }
        for yy in y0..<y1 {
            for xx in x0..<x1 {
                let i = (yy * width + xx) * 4
                buffer[i] = color.2
                buffer[i + 1] = color.1
                buffer[i + 2] = color.0
            }
        }
    }

    /// 用 5x7 点阵粗略画 ASCII 文本（只为模拟界面，不追求可读性）。
    private func drawText(_ text: String, x: Int, y: Int, scale: Int = 2) {
        var cursor = x
        for ch in text {
            let code = ch.asciiValue ?? 0x3F
            if code < 0x20 || code > 0x7E {
                cursor += 6 * scale
                continue
            }
            let glyph = MockRdpEngine.font[Int(code)]
            for row in 0..<5 {
                let rowBits = glyph[row]
                for col in 0..<5 {
                    let bit = (rowBits >> UInt8(4 - col)) & 1
                    if bit == 1 {
                        drawRect(x: cursor + col * scale, y: y + row * scale, w: scale, h: scale, color: (0xE8, 0xEE, 0xF8))
                    }
                }
            }
            cursor += 6 * scale
        }
    }

    private static let font: [[UInt8]] = {
        let full: [UInt8] = [0x1F, 0x11, 0x11, 0x11, 0x11]
        var table = [[UInt8]](repeating: full, count: 128)
        table[0x20] = [0x00, 0x00, 0x00, 0x00, 0x00]
        table[0x30] = [0x0E, 0x11, 0x11, 0x11, 0x0E]
        table[0x31] = [0x04, 0x0C, 0x04, 0x04, 0x0E]
        table[0x32] = [0x0E, 0x11, 0x06, 0x08, 0x1F]
        table[0x33] = [0x0E, 0x11, 0x06, 0x11, 0x0E]
        table[0x34] = [0x12, 0x12, 0x1F, 0x02, 0x02]
        table[0x35] = [0x1F, 0x10, 0x1E, 0x01, 0x1E]
        table[0x36] = [0x0E, 0x10, 0x1E, 0x11, 0x0E]
        table[0x37] = [0x1F, 0x01, 0x02, 0x04, 0x04]
        table[0x38] = [0x0E, 0x11, 0x0E, 0x11, 0x0E]
        table[0x39] = [0x0E, 0x11, 0x0F, 0x01, 0x0E]
        table[0x28] = [0x02, 0x04, 0x04, 0x04, 0x02]
        table[0x29] = [0x08, 0x04, 0x04, 0x04, 0x08]
        table[0x3A] = [0x00, 0x04, 0x00, 0x04, 0x00]
        return table
    }()
}
