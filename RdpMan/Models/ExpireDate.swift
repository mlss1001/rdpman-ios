import Foundation

/// 到期时间算法，移植自 Windows 版 `ExpireDate.h`。
///
/// - 日期格式统一用 yyyy-MM-dd，解析时也认 `2026/10/23`、`2026.10.23`、`2026年10月23日`、`20261023`。
/// - 「一个月」= 下个月的同一天再减一天（9 月 24 日 -> 10 月 23 日）。
/// - 剩余 <= 3 天或已过期 -> 需要提醒；颜色：已过期 黑/默认，<=3 天 红，其余 绿。
enum ExpireDate {
    private static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        return cal
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func format(_ date: Date) -> String {
        formatter.string(from: date)
    }

    static func parse(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")
            .trimmingCharacters(in: .whitespaces)

        let parts = s.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        var y = 0, m = 0, d = 0
        if parts.count == 1 {
            let digits = parts[0]
            guard digits.count == 8, let v = Int(digits) else { return nil }
            y = v / 10000
            m = (v / 100) % 100
            d = v % 100
        } else if parts.count >= 3 {
            guard let yy = Int(parts[0]), let mm = Int(parts[1]), let dd = Int(parts[2]) else { return nil }
            y = yy; m = mm; d = dd
        } else {
            return nil
        }
        guard y >= 1000, m >= 1, m <= 12, d >= 1, d <= 31 else { return nil }
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = TimeZone.current
        comps.year = y
        comps.month = m
        comps.day = d
        guard let date = calendar.date(from: comps) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == y, check.month == m, check.day == d else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func daysLeft(_ raw: String, today: Date = Date()) -> Int? {
        guard let target = parse(raw) else { return nil }
        let from = calendar.startOfDay(for: today)
        return calendar.dateComponents([.day], from: from, to: target).day
    }

    /// 下个月的今天再减一天。
    static func nextMonthExpire(from date: Date = Date()) -> String {
        let cal = calendar
        let start = cal.startOfDay(for: date)
        guard let nextMonth = cal.date(byAdding: .month, value: 1, to: start),
              let minusOne = cal.date(byAdding: .day, value: -1, to: nextMonth) else {
            return format(start)
        }
        return format(minusOne)
    }

    /// 「我已续费」：已过期的从今天起算，没过期的按它自己的日期 +1 个月。
    static func renew(base: String, today: Date = Date()) -> String {
        if let days = daysLeft(base, today: today), days >= 0, let date = parse(base) {
            return nextMonthExpire(from: date)
        }
        return nextMonthExpire(from: today)
    }

    enum Level {
        case expired
        case soon
        case ok
    }

    static func level(daysLeft: Int) -> Level {
        if daysLeft < 0 { return .expired }
        if daysLeft <= 3 { return .soon }
        return .ok
    }

    static func statusText(daysLeft: Int) -> String {
        if daysLeft < 0 { return "已过期 \(-daysLeft) 天" }
        if daysLeft == 0 { return "今天到期" }
        return "还有 \(daysLeft) 天"
    }
}
