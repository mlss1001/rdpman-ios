import Foundation

/// 一次按键：PS/2 set 1 扫描码（低 8 位）+ 是否扩展键（0xE0 前缀）。
struct KeyStroke: Equatable {
    let scancode: UInt16
    let extended: Bool
}

/// USB HID Usage（键盘页 0x07）到 PS/2 扫描码的映射。
/// iOS 的 `UIKeyboardHIDUsage`、`GCKeyCode` 的 rawValue 就是 HID Usage，两边共用。
enum KeyMap {
    static let leftCtrl = KeyStroke(scancode: 0x1D, extended: false)
    static let leftShift = KeyStroke(scancode: 0x2A, extended: false)
    static let leftAlt = KeyStroke(scancode: 0x38, extended: false)
    static let leftWin = KeyStroke(scancode: 0x5B, extended: true)
    static let rightAlt = KeyStroke(scancode: 0x38, extended: true)
    static let deleteKey = KeyStroke(scancode: 0x53, extended: true)

    private static let hidTable: [Int: KeyStroke] = {
        var t: [Int: KeyStroke] = [:]
        func put(_ usage: Int, _ code: UInt16, _ ext: Bool = false) {
            t[usage] = KeyStroke(scancode: code, extended: ext)
        }

        // a-z (0x04-0x1D) -> 0x1E..0x2C
        let letters: [UInt16] = [0x1E, 0x30, 0x2E, 0x20, 0x12, 0x21, 0x22, 0x23, 0x17,
                                 0x24, 0x25, 0x26, 0x32, 0x31, 0x18, 0x19, 0x10, 0x13,
                                 0x1F, 0x14, 0x16, 0x2F, 0x11, 0x2D, 0x15, 0x2C]
        for (i, code) in letters.enumerated() { put(0x04 + i, code) }

        // 1-9, 0
        let digits: [UInt16] = [0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B]
        for (i, code) in digits.enumerated() { put(0x1E + i, code) }

        put(0x28, 0x1C) // Return
        put(0x29, 0x01) // Escape
        put(0x2A, 0x0E) // Backspace
        put(0x2B, 0x0F) // Tab
        put(0x2C, 0x39) // Space
        put(0x2D, 0x0C) // - _
        put(0x2E, 0x0D) // = +
        put(0x2F, 0x1A) // [ {
        put(0x30, 0x1B) // ] }
        put(0x31, 0x2B) // \ |
        put(0x33, 0x27) // ; :
        put(0x34, 0x28) // ' "
        put(0x35, 0x29) // ` ~
        put(0x36, 0x33) // , <
        put(0x37, 0x34) // . >
        put(0x38, 0x35) // / ?
        put(0x39, 0x3A) // Caps Lock

        // F1..F12
        let fKeys: [UInt16] = [0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x40, 0x41, 0x42, 0x43, 0x44, 0x57, 0x58]
        for (i, code) in fKeys.enumerated() { put(0x3A + i, code) }

        put(0x46, 0x37, true)  // PrintScreen
        put(0x47, 0x46)        // Scroll Lock
        put(0x48, 0x45)        // Pause
        put(0x49, 0x52, true)  // Insert
        put(0x4A, 0x47, true)  // Home
        put(0x4B, 0x49, true)  // Page Up
        put(0x4C, 0x53, true)  // Delete Forward
        put(0x4D, 0x4F, true)  // End
        put(0x4E, 0x51, true)  // Page Down
        put(0x4F, 0x4D, true)  // Right Arrow
        put(0x50, 0x4B, true)  // Left Arrow
        put(0x51, 0x50, true)  // Down Arrow
        put(0x52, 0x48, true)  // Up Arrow
        put(0x53, 0x45)        // Num Lock
        put(0x54, 0x35, true)  // Keypad /
        put(0x55, 0x37, true)  // Keypad *
        put(0x56, 0x4A)        // Keypad -
        put(0x57, 0x4E)        // Keypad +
        put(0x58, 0x1C, true)  // Keypad Enter
        let keypadDigits: [UInt16] = [0x52, 0x4F, 0x50, 0x51, 0x4B, 0x4C, 0x4D, 0x47, 0x48, 0x49]
        for (i, code) in keypadDigits.enumerated() { put(0x59 + i, code) }
        put(0x63, 0x53)        // Keypad .

        // Modifiers
        put(0xE0, 0x1D)        // Left Control
        put(0xE1, 0x2A)        // Left Shift
        put(0xE2, 0x38)        // Left Alt
        put(0xE3, 0x5B, true)  // Left GUI (Command -> Windows key)
        put(0xE4, 0x1D, true)  // Right Control
        put(0xE5, 0x36)        // Right Shift
        put(0xE6, 0x38, true)  // Right Alt
        put(0xE7, 0x5C, true)  // Right GUI
        return t
    }()

    static func fromHID(_ usage: Int) -> KeyStroke? {
        hidTable[usage]
    }

    /// 软键盘输入的字符 -> 扫描码（只覆盖标准 US 布局可打出来的 ASCII）。
    static func fromCharacter(_ ch: Character) -> (stroke: KeyStroke, shift: Bool)? {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return nil }
        let c = Character(scalar)
        let lowerA = Int(Character("a").asciiValue ?? 0x61)
        let upperA = Int(Character("A").asciiValue ?? 0x41)
        if c >= "a" && c <= "z" {
            let offset = Int(scalar.value) - lowerA
            guard let stroke = KeyMap.fromHID(0x04 + offset) else { return nil }
            return (stroke, false)
        }
        if c >= "A" && c <= "Z" {
            let offset = Int(scalar.value) - upperA
            guard let stroke = KeyMap.fromHID(0x04 + offset) else { return nil }
            return (stroke, true)
        }
        let shiftMap: [Character: Character] = [
            "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6",
            "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=",
            "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",",
            ">": ".", "?": "/", "~": "`"
        ]
        if c == " " {
            guard let stroke = KeyMap.fromHID(0x2C) else { return nil }
            return (stroke, false)
        }
        if let plain = shiftMap[c] {
            let usage = hidUsage(forPlainCharacter: plain)
            if let stroke = KeyMap.fromHID(usage) { return (stroke, true) }
            return nil
        }
        let usage = hidUsage(forPlainCharacter: c)
        guard let stroke = KeyMap.fromHID(usage) else { return nil }
        return (stroke, false)
    }

    private static func hidUsage(forPlainCharacter c: Character) -> Int {
        if c >= "a" && c <= "z" {
            return 0x04 + Int(c.asciiValue ?? 0x61) - Int(Character("a").asciiValue ?? 0x61)
        }
        if c >= "1" && c <= "9" {
            return 0x1E + Int(c.asciiValue ?? 0x31) - Int(Character("1").asciiValue ?? 0x31)
        }
        switch c {
        case "0": return 0x27
        case "-": return 0x2D
        case "=": return 0x2E
        case "[": return 0x2F
        case "]": return 0x30
        case "\\": return 0x31
        case ";": return 0x33
        case "'": return 0x34
        case "`": return 0x35
        case ",": return 0x36
        case ".": return 0x37
        case "/": return 0x38
        case " ": return 0x2C
        default: return -1
        }
    }
}
