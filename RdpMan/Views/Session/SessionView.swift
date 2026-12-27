import SwiftUI
import UIKit

struct SessionView: View {
    @EnvironmentObject var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    let request: SessionRequest

    @StateObject private var model = SessionViewModel()
    @State private var fullScreen = true
    @State private var showKeys = false
    @State private var touchpadMode = false
    @State private var started = false
    @State private var hardware = HardwareKeyboardReader()

    @State private var ctrlDown = false
    @State private var altDown = false
    @State private var shiftDown = false
    @State private var winDown = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                if fullScreen {
                    screenView
                } else {
                    let box = windowBox(in: geo.size)
                    screenView
                        .frame(width: box.width, height: box.height)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.25), lineWidth: 1))
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .ignoresSafeArea(fullScreen ? .all : [])

            VStack(spacing: 0) {
                connectionBar
                Spacer()
                if showKeys {
                    keyBar.padding(.bottom, 6)
                }
            }

            if model.state != .connected {
                statusOverlay
            }

            SoftKeyboardProxy(isActive: showKeys,
                              onText: { text in model.sendUnicodeText(text) },
                              onDelete: { model.sendBackspace() })
                .frame(width: 1, height: 1)
                .opacity(0.01)
        }
        .onAppear { startIfNeeded() }
        .onDisappear {
            hardware.stop()
            model.disconnect()
        }
        .statusBarHidden(fullScreen)
    }

    private var screenView: some View {
        RdpScreenView(model: model, touchpadMode: touchpadMode)
    }

    private var connectionBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.caption)
            Text("\(request.server.displayHost):\(request.server.normalizedPort)")
                .font(.caption.monospacedDigit())
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                touchpadMode.toggle()
            } label: {
                Image(systemName: touchpadMode ? "hand.point.up.left.fill" : "hand.point.up.left")
            }
            .accessibilityLabel("触控板模式")
            Button {
                showKeys.toggle()
            } label: {
                Image(systemName: "keyboard")
            }
            .accessibilityLabel("软键盘")
            Button {
                fullScreen.toggle()
            } label: {
                Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .accessibilityLabel(fullScreen ? "窗口模式" : "全屏模式")
            Button {
                closeSession()
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("断开连接")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.top, 6)
        .padding(.horizontal, 10)
    }

    private var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                modifierButton("Ctrl", isOn: $ctrlDown)
                modifierButton("Alt", isOn: $altDown)
                modifierButton("Shift", isOn: $shiftDown)
                modifierButton("⊞", isOn: $winDown)
                keyButton("Esc") { tapStroke(KeyStroke(scancode: 0x01, extended: false)) }
                keyButton("Tab") { tapStroke(KeyStroke(scancode: 0x0F, extended: false)) }
                keyButton("⌫") { model.sendBackspace() }
                keyButton("↵") { tapStroke(KeyStroke(scancode: 0x1C, extended: false)) }
                keyButton("←") { tapStroke(KeyStroke(scancode: 0x4B, extended: true)) }
                keyButton("↑") { tapStroke(KeyStroke(scancode: 0x48, extended: true)) }
                keyButton("↓") { tapStroke(KeyStroke(scancode: 0x50, extended: true)) }
                keyButton("→") { tapStroke(KeyStroke(scancode: 0x4D, extended: true)) }
                keyButton("Ctrl+Alt+Del") { model.ctrlAltDel() }
                keyButton("Win+D") { model.sendCombo([KeyMap.leftWin, KeyStroke(scancode: 0x20, extended: false)]) }
                keyButton("Win+E") { model.sendCombo([KeyMap.leftWin, KeyStroke(scancode: 0x12, extended: false)]) }
                keyButton("Win+Tab") { model.sendCombo([KeyMap.leftWin, KeyStroke(scancode: 0x0F, extended: false)]) }
                keyButton("Alt+Tab") { model.sendCombo([KeyMap.leftAlt, KeyStroke(scancode: 0x0F, extended: false)]) }
                keyButton("Alt+F4") { model.sendCombo([KeyMap.leftAlt, KeyStroke(scancode: 0x3E, extended: false)]) }
                keyButton("Ctrl+Esc") { model.sendCombo([KeyMap.leftCtrl, KeyStroke(scancode: 0x01, extended: false)]) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 8)
    }

    private func modifierButton(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isOn.wrappedValue ? Color.accentColor : Color.white.opacity(0.15), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private func keyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.15), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private var statusOverlay: some View {
        VStack(spacing: 14) {
            switch model.state {
            case .idle, .connecting, .reconnecting:
                ProgressView()
                    .scaleEffect(1.3)
                Text(statusTitle)
                    .foregroundStyle(.white)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.yellow)
                Text(message)
                    .foregroundStyle(.white)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                statusButtons
            case .disconnected(let message):
                Text(message ?? "连接已断开")
                    .foregroundStyle(.white)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                statusButtons
            case .connected:
                EmptyView()
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
        .padding(32)
    }

    private var statusButtons: some View {
        HStack(spacing: 12) {
            Button("关闭") { closeSession() }
                .buttonStyle(.bordered)
                .tint(.gray)
            Button("重试") { retry() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var statusTitle: String {
        switch model.state {
        case .reconnecting: return "正在重新连接…"
        case .connecting: return "正在连接…"
        default: return "准备连接…"
        }
    }

    private var pixelScreenSize: CGSize {
        let bounds = UIScreen.main.bounds
        let scale = UIScreen.main.scale
        return CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    private func windowBox(in size: CGSize) -> CGSize {
        let rw = CGFloat(max(model.remoteWidth, 1366))
        let rh = CGFloat(max(model.remoteHeight, 768))
        let aspect = rw / rh
        let maxW = size.width * 0.92
        let maxH = size.height * 0.72
        var w = maxW
        var h = w / aspect
        if h > maxH {
            h = maxH
            w = h * aspect
        }
        return CGSize(width: w, height: h)
    }

    private func makeConfig() -> RdpConfig {
        let settings = store.settings
        let size = settings.desktopSize(screenPixelSize: pixelScreenSize)
        return RdpConfig(host: request.server.host(useWAN: settings.useWAN),
                         port: request.server.normalizedPort,
                         username: request.server.username,
                         password: request.password,
                         width: size.width,
                         height: size.height,
                         colorDepth: settings.colorDepth,
                         sendWinKeys: settings.sendWinKeys,
                         autoReconnect: settings.autoReconnect,
                         ignoreCertificate: true)
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        touchpadMode = store.settings.touchpadMode
        hardware.onKey = { stroke, down in
            model.sendKey(stroke, down: down)
        }
        hardware.start()
        model.connect(makeConfig())
    }

    private func retry() {
        model.connect(makeConfig())
    }

    private func closeSession() {
        model.disconnect()
        dismiss()
    }

    private func tapStroke(_ stroke: KeyStroke) {
        if shiftDown { model.sendKey(KeyMap.leftShift, down: true) }
        if ctrlDown { model.sendKey(KeyMap.leftCtrl, down: true) }
        if altDown { model.sendKey(KeyMap.leftAlt, down: true) }
        if winDown { model.sendKey(KeyMap.leftWin, down: true) }
        model.sendKeyStroke(stroke)
        if winDown { model.sendKey(KeyMap.leftWin, down: false) }
        if altDown { model.sendKey(KeyMap.leftAlt, down: false) }
        if ctrlDown { model.sendKey(KeyMap.leftCtrl, down: false) }
        if shiftDown { model.sendKey(KeyMap.leftShift, down: false) }
        ctrlDown = false
        altDown = false
        shiftDown = false
        winDown = false
    }
}
