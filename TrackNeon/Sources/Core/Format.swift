import Foundation

enum Format {
    static let dot = " · "
    static let times = " × "
    static let compactFrom = 100_000

    private static let enDisplayLocale = Locale(identifier: "en_US")

    private static let intFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = enDisplayLocale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    private static let longDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "EEEE, MMM d"
        return f
    }()

    private static let shortMonthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMM"
        return f
    }()

    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    private static let shortMonthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMM yyyy"
        return f
    }()

    private static let fullMonthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMMM"
        return f
    }()

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMM d"
        return f
    }()

    private static let yearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "yyyy"
        return f
    }()

    private static let shortDayYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    /// Always the Western year, whatever calendar the phone uses.
    private static let fileDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let monthTwoYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = enDisplayLocale
        f.dateFormat = "MMM yy"
        return f
    }()

    static func displayWeight(_ kg: Double?, unit: WeightUnit) -> String {
        guard let kg else { return "" }
        let raw = kg * (unit == .lb ? Limits.lbPerKg : 1)
        let rounded = (raw * 100).rounded() / 100
        if let whole = Int(exactly: rounded) { return String(whole) }
        let s = String(format: "%.2f", rounded)
        return s.hasSuffix("0") ? String(s.dropLast()) : s
    }

    static func weightInKg(_ value: String, unit: WeightUnit) -> Double? {
        let decimal = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard decimal.range(of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#, options: .regularExpression) != nil,
              let num = Double(decimal) else { return nil }
        return num / (unit == .lb ? Limits.lbPerKg : 1)
    }

    static func weight(_ kg: Double?, unit: WeightUnit) -> String {
        let s = displayWeight(kg, unit: unit)
        return "\(s.isEmpty ? "0" : s) \(unit.rawValue)"
    }

    static func setText(kg: Double?, reps: Int?, unit: WeightUnit) -> String {
        let left = (kg ?? 0) != 0 ? weight(kg, unit: unit) : "Bodyweight"
        return "\(left)\(times)\(reps ?? 0)"
    }

    /// A logged set in few words: "80 kg × 8", or "12 reps" without a weight.
    static func shortSet(kg: Double?, reps: Int, unit: WeightUnit) -> String {
        (kg ?? 0) != 0 ? setText(kg: kg, reps: reps, unit: unit) : plural(reps, "rep")
    }

    static func number(_ value: Int) -> String {
        intFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func total(_ kg: Double, unit: WeightUnit, compact: Bool = false) -> String {
        let n = Int((kg * (unit == .lb ? Limits.lbPerKg : 1)).rounded())
        if compact && n >= compactFrom {
            if n >= 1_000_000 {
                let m = Double(n) / 1_000_000
                return String(format: "%.1fM", m).replacingOccurrences(of: ".0M", with: "M")
            }
            let k = Int((Double(n) / 1000).rounded())
            return "\(k)K"
        }
        return number(n)
    }

    static func liftWeight(_ kg: Double, kind: LoadKind, unit: WeightUnit, target: Bool = false) -> String {
        let step: Double = unit == .lb ? 5 : 2.5
        let shown = Double(displayWeight(kg, unit: unit)) ?? 0
        let valueStr: String
        if !target {
            valueStr = displayWeight(kg, unit: unit)
        } else {
            let stepped = (kind == .assisted ? floor(shown / step + 1e-6) : ceil(shown / step - 1e-6)) * step
            valueStr = displayWeight(stepped / (unit == .lb ? Limits.lbPerKg : 1), unit: unit)
        }
        if kind == .weight { return "\(valueStr) \(unit.rawValue)" }
        if (Double(valueStr) ?? 0) == 0 { return "Bodyweight" }
        return "BW \(kind == .assisted ? "−" : "+") \(valueStr) \(unit.rawValue)"
    }

    static func wholeRange(min minKg: Double, max maxKg: Double, unit: WeightUnit) -> String {
        let factor = unit == .lb ? Limits.lbPerKg : 1
        let low = Int(ceil(minKg * factor))
        let high = Int(floor(maxKg * factor))
        return "\(number(low)) to \(number(high)) \(unit.rawValue)"
    }

    static func duration(_ seconds: Double) -> String {
        let s = max(0, Int(floor(seconds)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func longDay(_ ms: Int64) -> String {
        longDayFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func shortMonth(_ ms: Int64) -> String {
        shortMonthFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func monthYear(_ date: Date) -> String {
        monthYearFormatter.string(from: date)
    }

    static func fullMonth(_ date: Date) -> String {
        fullMonthFormatter.string(from: date)
    }

    static func shortDay(_ ms: Int64) -> String {
        shortDayFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func year(_ ms: Int64) -> String {
        yearFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func shortDayYear(_ date: Date) -> String {
        shortDayYearFormatter.string(from: date)
    }

    static func shortDayYear(_ ms: Int64) -> String {
        shortDayYearFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    /// Today's date for the name of an exported file.
    static func fileDay(_ ms: Int64) -> String {
        fileDayFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func monthTwoYear(_ ms: Int64) -> String {
        monthTwoYearFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func months(_ range: (Int64, Int64)) -> String {
        let a = shortMonthYearFormatter.string(from: Date(timeIntervalSince1970: Double(range.0) / 1000))
        let b = shortMonthYearFormatter.string(from: Date(timeIntervalSince1970: Double(range.1) / 1000))
        return a == b ? a : "\(a) – \(b)"
    }

    /// Short workout length: `52m`, `1h 50m`, `2h`.
    static func hoursMinutes(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func plural(_ count: Int, _ word: String) -> String {
        "\(count) \(count == 1 ? word : "\(word)s")"
    }

    static func ago(_ ms: Int64, now: Int64 = nowMs()) -> String {
        let cal = Calendar.current
        let d1 = cal.startOfDay(for: Date(timeIntervalSince1970: Double(ms) / 1000))
        let d2 = cal.startOfDay(for: Date(timeIntervalSince1970: Double(now) / 1000))
        let days = cal.dateComponents([.day], from: d1, to: d2).day ?? 0
        if days <= 1 { return days == 1 ? "Yesterday" : "Today" }
        return "\(days) days ago"
    }
}
