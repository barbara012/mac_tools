import Foundation

public enum Formatters {
    public static func formatSpeed(_ bytesPerSec: Int64) -> String {
        let b = max(0, bytesPerSec)
        if b < 1024 {
            return "\(b) B/s"
        } else if b < 1024 * 1024 {
            let kb = Double(b) / 1024.0
            return kb >= 100 ? String(format: "%.0f KB/s", kb) : String(format: "%.1f KB/s", kb)
        } else if b < 1024 * 1024 * 1024 {
            let mb = Double(b) / (1024.0 * 1024.0)
            return mb >= 100 ? String(format: "%.0f MB/s", mb) : String(format: "%.2f MB/s", mb)
        } else {
            let gb = Double(b) / (1024.0 * 1024.0 * 1024.0)
            return String(format: "%.2f GB/s", gb)
        }
    }

    public static func formatCompactSpeed(_ bytesPerSec: Int64) -> String {
        let b = max(0, bytesPerSec)
        if b < 1024 {
            return String(format: "%3d B/s", b)
        } else if b < 1024 * 1024 {
            let kb = Double(b) / 1024.0
            return kb >= 100 ? String(format: "%3.0f K/s", kb) : String(format: "%3.1f K/s", kb)
        } else if b < 1024 * 1024 * 1024 {
            let mb = Double(b) / (1024.0 * 1024.0)
            return mb >= 100 ? String(format: "%3.0f M/s", mb) : String(format: "%3.1f M/s", mb)
        } else {
            let gb = Double(b) / (1024.0 * 1024.0 * 1024.0)
            return String(format: "%3.1f G/s", gb)
        }
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let b = max(0, bytes)
        if b < 1024 {
            return "\(b) B"
        } else if b < 1024 * 1024 {
            return String(format: "%.1f KB", Double(b) / 1024.0)
        } else if b < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB", Double(b) / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB", Double(b) / (1024.0 * 1024.0 * 1024.0))
        }
    }

    public static func formatUptime(since: Date?, now: Date = Date()) -> String {
        guard let since else { return "00:00:00" }
        let total = max(0, Int(now.timeIntervalSince(since)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    public static func formatDuration(since: Date, now: Date = Date()) -> String {
        let sec = max(0, Int(now.timeIntervalSince(since)))
        if sec < 60 { return "\(sec)s" }
        if sec < 3600 { return "\(sec / 60)m \(sec % 60)s" }
        return "\(sec / 3600)h \((sec % 3600) / 60)m"
    }

    public static func formatLatency(_ ms: Int?) -> String {
        guard let ms else { return "--" }
        if ms <= 0 { return "超时" }
        return "\(ms) ms"
    }

    public static func groupTypeLabel(_ type: String) -> String {
        switch type.lowercased() {
        case "select", "selector": return "手动选择"
        case "url-test", "urltest": return "自动测速"
        case "fallback": return "故障转移"
        case "load-balance", "loadbalance": return "负载均衡"
        default: return type
        }
    }

    public static func formatTimestamp(_ ms: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0)
        return date.formatted(
            Date.FormatStyle()
                .month(.twoDigits)
                .day(.twoDigits)
                .hour(.twoDigits(amPM: .omitted))
                .minute(.twoDigits)
        )
    }

    public static func formatExpiry(_ unixSeconds: Int64?, now: Date = Date()) -> String? {
        guard let unixSeconds, unixSeconds > 0 else { return nil }
        let expDate = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
        let dateStr = expDate.formatted(
            Date.ISO8601FormatStyle(timeZone: .current)
                .year()
                .month()
                .day()
        )
        let cal = Calendar.current
        let startNow = cal.startOfDay(for: now)
        let startExp = cal.startOfDay(for: expDate)
        let days = cal.dateComponents([.day], from: startNow, to: startExp).day ?? 0
        if expDate < now && days <= 0 {
            return "\(dateStr) · 已到期"
        } else if days == 0 {
            return "\(dateStr) · 今日到期"
        } else {
            return "\(dateStr) · 剩 \(days) 天"
        }
    }
}
