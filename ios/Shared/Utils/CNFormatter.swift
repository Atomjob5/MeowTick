import Foundation

public enum CNFormatter {
    /// 格式化市值（元）：如 "¥1.28万亿" 或 "¥39.65亿" 或 "¥6,742亿"
    public static func formatYuan(_ value: Double?, signed: Bool = false) -> String {
        guard let value, value.isFinite else { return "--" }
        let absVal = abs(value)
        let prefix = signed ? (value >= 0 ? "+" : "-") : (value < 0 ? "-" : "")
        let currency = signed ? "" : "¥"
        if absVal >= 1e12 {
            return String(format: "%@%@%.2f万亿", prefix, currency, absVal / 1e12)
        } else if absVal >= 1e11 {
            return String(format: "%@%@%.0f亿", prefix, currency, absVal / 1e8)
        } else if absVal >= 1e8 {
            return String(format: "%@%@%.2f亿", prefix, currency, absVal / 1e8)
        } else if absVal >= 1e4 {
            return String(format: "%@%@%.1f万", prefix, currency, absVal / 1e4)
        } else {
            return String(format: "%@%@%.0f", prefix, currency, absVal)
        }
    }

    /// 分离数字主体与单位，供 Hero 大字排版："¥1.28" + "万亿"
    public static func splitYuanParts(_ value: Double) -> (main: String, unit: String) {
        let absVal = abs(value)
        let sign = value < 0 ? "-" : ""
        if absVal >= 1e12 {
            return (String(format: "%@¥%.2f", sign, absVal / 1e12), "万亿")
        } else if absVal >= 1e11 {
            return (String(format: "%@¥%.0f", sign, absVal / 1e8), "亿")
        } else if absVal >= 1e8 {
            return (String(format: "%@¥%.1f", sign, absVal / 1e8), "亿")
        } else if absVal >= 1e4 {
            return (String(format: "%@¥%.1f", sign, absVal / 1e4), "万")
        } else {
            return (String(format: "%@¥%.0f", sign, absVal), "元")
        }
    }

    /// 格式化份额（份）：如 "561.0亿份" 或 "+2.85亿份"
    public static func formatShares(_ shares: Double?, signed: Bool = false, compactUnit: Bool = false) -> String {
        guard let shares, shares.isFinite else { return "--" }
        let absVal = abs(shares)
        let sign = signed ? (shares >= 0 ? "+" : "-") : (shares < 0 ? "-" : "")
        let unitSuffix = compactUnit ? "" : "份"
        if absVal >= 1e11 {
            return String(format: "%@%.1f亿%@", sign, absVal / 1e8, unitSuffix)
        } else if absVal >= 1e8 {
            return String(format: "%@%.2f亿%@", sign, absVal / 1e8, unitSuffix)
        } else if absVal >= 1e6 {
            return String(format: "%@%.2f亿%@", sign, absVal / 1e8, unitSuffix)
        } else if absVal >= 1e4 {
            return String(format: "%@%.1f万%@", sign, absVal / 1e4, unitSuffix)
        } else {
            return String(format: "%@%.0f%@", sign, absVal, unitSuffix)
        }
    }

    public static func formatPercent(_ pct: Double?, signed: Bool = false, decimals: Int = 2) -> String {
        guard let pct, pct.isFinite else { return "--" }
        if signed {
            return String(format: "%@%.\(decimals)f%%", pct >= 0 ? "+" : "-", abs(pct))
        }
        return String(format: "%.\(decimals)f%%", pct)
    }

    public static func formatPrice(_ price: Double?) -> String {
        guard let price, price.isFinite else { return "--" }
        return String(format: "¥%.3f", price)
    }

    public static func shortDate(_ isoDate: String?) -> String {
        guard let isoDate, isoDate.count >= 10 else { return "--" }
        return String(isoDate.dropFirst(5).prefix(5))
    }

    public static func slashDate(_ isoDate: String?) -> String {
        shortDate(isoDate).replacingOccurrences(of: "-", with: "/")
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.1f MB", kb / 1024.0)
    }

    /// 根据行情日与图区间计算起始 YYYY-MM-DD
    public static func sinceDateString(for range: ChartRange, from tradeDate: String) -> String? {
        guard let days = range.approximateDaysBack else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let anchor = df.date(from: String(tradeDate.prefix(10))) ?? Date()
        guard let start = Calendar(identifier: .gregorian).date(byAdding: .day, value: -days, to: anchor) else {
            return nil
        }
        return df.string(from: start)
    }
}
