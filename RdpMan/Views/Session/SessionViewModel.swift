import Foundation
import UIKit

/// 会话画布与内核之间的粘合层：接收内核回调（后台线程），合并脏区域，
/// 以约 15fps 在主线程序列化为 CGImage 给 SwiftUI 显示。
final class SessionViewModel: ObservableObject {
    @Published var state: RdpState = .idle
    @Published var image: CGImage?
    @Published var remoteWidth: Int = 0
    @Published var remoteHeight: Int = 0

    private let engine: RdpEngine
    private let lock = NSLock()
    private var pixels: [UInt8] = []
    private var width = 0
    private var height = 0
    private var stride = 0
    private var needsImage = false
    private var flushTimer: Timer?
    private var stateText: String?
    private var cursorX = 0
    private var cursorY = 0
    private var lastConfig: RdpConfig?

    init(engine: RdpEngine = RdpEngineFactory.make()) {
        self.engine = engine
        engine.onState = { [weak self] newState in
            DispatchQueue.main.async {
                self?.applyState(newState)
            }
        }
        engine.onResize = { [weak self] w, h in
            self?.handleResize(w, h)
        }
        engine.onFrame = { [weak self] update in
            self?.ingest(update)
        }
        flushTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            self?.flushIfNeeded()
        }
    }

    deinit {
        flushTimer?.invalidate()
        engine.disconnect()
    }

    var statusMessage: String? {
        stateText
    }

    // MARK: - 生命周期

    func connect(_ config: RdpConfig) {
        lastConfig = config
        stateText = nil
        lock.lock()
        pixels = []
        width = 0
        height = 0
        stride = 0
        needsImage = false
        lock.unlock()
        image = nil
        remoteWidth = 0
        remoteHeight = 0
        engine.connect(config)
    }

    func reconnect() {
        if let config = lastConfig {
            connect(config)
        }
    }

    func disconnect() {
        engine.disconnect()
    }

    private func applyState(_ newState: RdpState) {
        state = newState
        switch newState {
        case .failed(let message):
            stateText = message
        case .disconnected(let message):
            stateText = message ?? "连接已断开"
        default:
            stateText = nil
        }
    }

    private func handleResize(_ w: Int, _ h: Int) {
        lock.lock()
        width = w
        height = h
        stride = w * 4
        pixels = [UInt8](repeating: 0, count: stride * h)
        needsImage = false
        cursorX = w / 2
        cursorY = h / 2
        lock.unlock()
        DispatchQueue.main.async {
            self.remoteWidth = w
            self.remoteHeight = h
        }
    }

    private func ingest(_ update: RdpFrameUpdate) {
        lock.lock()
        if width != update.width || height != update.height || pixels.count != update.stride * update.height {
            width = update.width
            height = update.height
            stride = update.stride
            pixels = [UInt8](repeating: 0, count: stride * height)
        }
        let x0 = max(0, min(update.x, width))
        let y0 = max(0, min(update.y, height))
        let x1 = max(x0, min(update.x + update.w, width))
        let y1 = max(y0, min(update.y + update.h, height))
        let copyW = (x1 - x0) * 4
        if copyW > 0 && y1 > y0 && update.pixels.count >= update.stride * update.height {
            update.pixels.withUnsafeBytes { srcRaw in
                guard let src = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                pixels.withUnsafeMutableBytes { dstRaw in
                    guard let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                    for row in y0..<y1 {
                        let s = row * update.stride + x0 * 4
                        let d = row * stride + x0 * 4
                        memcpy(dst + d, src + s, copyW)
                    }
                }
            }
            needsImage = true
        }
        lock.unlock()
    }

    private func flushIfNeeded() {
        lock.lock()
        let dirty = needsImage
        let w = width
        let h = height
        let s = stride
        let snapshot: Data
        if dirty && w > 0 && h > 0 {
            snapshot = Data(pixels)
            needsImage = false
        } else {
            snapshot = Data()
        }
        lock.unlock()
        guard dirty, w > 0, h > 0, snapshot.count == s * h else { return }
        guard let provider = CGDataProvider(data: snapshot as CFData) else { return }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: s, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: bitmapInfo, provider: provider, decode: nil,
                               shouldInterpolate: false, intent: .defaultIntent) else { return }
        image = cg
    }

    // MARK: - 输入

    func sendKey(_ stroke: KeyStroke, down: Bool) {
        engine.sendKey(scancode: stroke.scancode, extended: stroke.extended, down: down)
    }

    func sendKeyStroke(_ stroke: KeyStroke) {
        sendKey(stroke, down: true)
        sendKey(stroke, down: false)
    }

    func sendCombo(_ strokes: [KeyStroke]) {
        for s in strokes { sendKey(s, down: true) }
        for s in strokes.reversed() { sendKey(s, down: false) }
    }

    func sendUnicodeText(_ text: String) {
        for ch in text {
            if let mapped = KeyMap.fromCharacter(ch) {
                if mapped.shift { sendKey(KeyMap.leftShift, down: true) }
                sendKeyStroke(mapped.stroke)
                if mapped.shift { sendKey(KeyMap.leftShift, down: false) }
            } else {
                for unit in ch.utf16 {
                    engine.sendUnicode(unit, down: true)
                    engine.sendUnicode(unit, down: false)
                }
            }
        }
    }

    func sendBackspace() {
        sendKeyStroke(KeyStroke(scancode: 0x0E, extended: false))
    }

    func ctrlAltDel() {
        engine.sendCtrlAltDel()
    }

    func pointerMove(x: Int, y: Int) {
        let cx = clampX(x)
        let cy = clampY(y)
        cursorX = cx
        cursorY = cy
        engine.pointerMove(x: cx, y: cy)
    }

    func pointerButton(x: Int, y: Int, button: RdpMouseButton, down: Bool) {
        let cx = clampX(x)
        let cy = clampY(y)
        cursorX = cx
        cursorY = cy
        engine.pointerButton(x: cx, y: cy, button: button, down: down)
    }

    func click(at x: Int, y: Int, button: RdpMouseButton) {
        pointerMove(x: x, y: y)
        pointerButton(x: x, y: y, button: button, down: true)
        pointerButton(x: x, y: y, button: button, down: false)
    }

    func pointerWheel(x: Int, y: Int, delta: Int) {
        engine.pointerWheel(x: clampX(x), y: clampY(y), delta: delta)
    }

    func currentCursor() -> (x: Int, y: Int) {
        (cursorX, cursorY)
    }

    private func clampX(_ x: Int) -> Int {
        let w = remoteWidth > 0 ? remoteWidth : max(width, 1)
        return min(max(x, 0), max(w - 1, 0))
    }

    private func clampY(_ y: Int) -> Int {
        let h = remoteHeight > 0 ? remoteHeight : max(height, 1)
        return min(max(y, 0), max(h - 1, 0))
    }
}
