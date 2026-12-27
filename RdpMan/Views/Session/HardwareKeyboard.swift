import Foundation
import GameController

/// 外接键盘（蓝牙 / 妙控键盘 / 智能键盘）读取：
/// 用 GameController 的 GCKeyboard 拿 HID 按键的按下/抬起，Command 键映射为 Windows 键。
final class HardwareKeyboardReader {
    var onKey: ((KeyStroke, Bool) -> Void)?

    private var keyboard: GCKeyboard?
    private var observers: [NSObjectProtocol] = []

    func start() {
        stop()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.attach()
        })
        observers.append(center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.attach()
        })
        attach()
    }

    func stop() {
        keyboard?.keyboardInput?.keyChangedHandler = nil
        keyboard = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func attach() {
        keyboard?.keyboardInput?.keyChangedHandler = nil
        keyboard = GCKeyboard.coalesced
        keyboard?.keyboardInput?.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            guard let self = self else { return }
            guard let stroke = KeyMap.fromHID(Int(keyCode.rawValue)) else { return }
            self.onKey?(stroke, pressed)
        }
    }
}
