import Foundation

/// 解析旧版 `SvrList.ini`（fuwuqi 的 [ServerItemN] 段）。
/// 旧文件里的 Password 是老程序自己的加密串，本 App 不解，导入后密码留空由用户补填。
enum IniImport {
    static func parse(_ text: String) -> [ServerItem] {
        var items: [ServerItem] = []
        var current: [String: String]?
        var currentSection = ""

        func flush() {
            guard let kv = current, currentSection.hasPrefix("ServerItem") else { return }
            let server = (kv["Server"] ?? "").trimmingCharacters(in: .whitespaces)
            guard !server.isEmpty else { return }
            var item = ServerItem()
            item.dxIP = server
            if let p = kv["Port"], let port = Int(p), port > 0, port <= 65535 {
                item.port = port
            }
            item.username = kv["User"] ?? ""
            item.note = kv["Description"] ?? ""
            item.group = kv["GroupId"] ?? ""
            item.password = ""
            items.append(item)
        }

        for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                currentSection = String(line.dropFirst().dropLast())
                current = currentSection.hasPrefix("ServerItem") ? [:] : nil
                continue
            }
            guard current != nil, let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            current?[key] = value
        }
        flush()
        return items
    }

    /// 读取 INI 文件。旧文件多为 GBK 编码，先按 UTF-8 试，失败再按 GB18030。
    static func parse(fileURL: URL) -> [ServerItem] {
        let data = (try? Data(contentsOf: fileURL)) ?? Data()
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))
            ?? ""
        return parse(text)
    }
}
