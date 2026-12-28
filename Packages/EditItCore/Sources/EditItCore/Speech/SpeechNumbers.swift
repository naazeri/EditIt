import Foundation

/// Writes numbers out as Persian words: the voice has no idea how to read digits in Persian.
public enum SpeechNumbers {
    /// Every number in `text` as words: prices, percentages, times, dates, phone numbers,
    /// versions, ranges, decimals and plain numbers.
    public static func spellOut(_ text: String) -> String {
        var s = latinDigits(text)
        guard s.utf8.contains(where: { $0 >= 0x30 && $0 <= 0x39 }) else { return s }
        s = phone.replace(s) { m in
            let d = Array(m[0]!.filter(\.isNumber))
            return [d[0..<4], d[4..<7], d[7..<9], d[9...]].map { digits(String($0)) }.joined(separator: "، ")
        }
        s = date.replace(s) { m in
            guard let year = Int(m[1]!), let month = Int(m[2]!), let day = Int(m[3]!),
                  (1...12).contains(month), (1...31).contains(day) else { return m[0]! }
            let months = (1200..<1600).contains(year) ? jalaliMonths : year > 1700 ? gregorianMonths : nil
            guard let months else { return m[0]! }
            return "\(words(day)) \(months[month - 1]) \(words(year))"
        }
        s = time.replace(s) { m in
            let minutes = Int(m[2]!)!
            return words(Int(m[1]!)!) + (minutes > 0 ? " و \(words(minutes)) دقیقه" : "")
        }
        s = version.replace(s) { m in m[0]!.split(separator: ".").map { digits(String($0)) }.joined(separator: " نقطه ") }
        for (pattern, name) in currencies { s = pattern.replace(s) { m in "\(m[1]!) \(name)" } }
        s = percent.replace(s) { _ in " درصد" }
        s = areaCode.replace(s) { m in "\(m[1]!)، " }
        s = range.replace(s) { m in "\(m[1]!) تا " }
        s = negative.replace(s) { _ in "منفی " }
        s = decimal.replace(s) { m in "\(number(m[1]!)) ممیز \(digits(m[2]!))" }
        return plain.replace(s) { m in number(m[0]!) }
    }

    /// Persian and Arabic digits and separators as their Latin counterparts.
    static func latinDigits(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x06F0...0x06F9: result.append(Unicode.Scalar(scalar.value - 0x06F0 + 0x30)!)
            case 0x0660...0x0669: result.append(Unicode.Scalar(scalar.value - 0x0660 + 0x30)!)
            case 0x066A: result.append("%")
            case 0x066B: result.append(".")
            case 0x066C: result.append(",")
            default: result.append(scalar)
            }
        }
        return String(result)
    }

    public static func words(_ n: Int) -> String {
        if n < 20 { return ones[n] }
        if n < 100 { return join(tens[n / 10], n % 10) }
        if n < 1000 { return join(hundreds[n / 100], n % 100) }
        for (value, name) in [(1_000_000_000, "میلیارد"), (1_000_000, "میلیون"), (1000, "هزار")] where n >= value {
            let count = n / value
            return join(value == 1000 && count == 1 ? name : "\(words(count)) \(name)", n % value)
        }
        return ""
    }

    private static func join(_ head: String, _ rest: Int) -> String { rest == 0 ? head : "\(head) و \(words(rest))" }

    private static func number(_ text: String) -> String { digits(text.replacingOccurrences(of: ",", with: "")) }

    /// A run of digits as one number, its leading zeros read one by one. Very long runs (card and
    /// account numbers) are read digit by digit.
    private static func digits(_ text: String) -> String {
        if text.count > 12 { return text.compactMap { $0.wholeNumberValue.map(words) }.joined(separator: " ") }
        let zeros = min(text.prefix { $0 == "0" }.count, text.count - 1)
        return (Array(repeating: ones[0], count: zeros) + [words(Int(text.dropFirst(zeros)) ?? 0)]).joined(separator: " ")
    }

    private static let ones = "صفر یک دو سه چهار پنج شش هفت هشت نه ده یازده دوازده سیزده چهارده پانزده شانزده هفده هجده نوزده"
        .components(separatedBy: " ")
    private static let tens = "- - بیست سی چهل پنجاه شصت هفتاد هشتاد نود".components(separatedBy: " ")
    private static let hundreds = "- صد دویست سیصد چهارصد پانصد ششصد هفتصد هشتصد نهصد".components(separatedBy: " ")
    private static let gregorianMonths = "ژانویه فوریه مارچ آپریل می جون جولای آگوست سپتامبر اکتبر نوامبر دسامبر"
        .components(separatedBy: " ")
    private static let jalaliMonths = "فروردین اردیبهشت خرداد تیر مرداد شهریور مهر آبان آذر دی بهمن اسفند"
        .components(separatedBy: " ")

    private static let n = #"(?:\d{1,3}(?:,\d{3})+(?!\d)|\d+)"#
    private static let phone = Pattern(#"(?<!\d)09\d{2}[ \-]?\d{3}[ \-]?\d{2}[ \-]?\d{2}(?!\d)"#)
    private static let date = Pattern(#"(?<!\d)(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?!\d)"#)
    private static let time = Pattern(#"(?<![\d:])(\d{1,2}):(\d{2})(?![\d:])"#)
    private static let version = Pattern(#"(?<![\d.])\d+(?:\.\d+){2,}"#)
    private static let currencies = [("$", "دلار"), ("€", "یورو"), ("£", "پوند")].map { symbol, name in
        (Pattern("\\\(symbol)\\s?(\(n)(?:\\.\\d+)?)"), name)
    }
    private static let percent = Pattern(#"\s?%"#)
    private static let areaCode = Pattern(#"(?<![\d.])(0\d+)\s?[-–]\s?(?=\d)"#)
    private static let range = Pattern("(\(n))\\s?[-–]\\s?(?=\(n))")
    private static let negative = Pattern(#"(?<![\w])[-−](?=\d)"#)
    private static let decimal = Pattern("(\(n))\\.(\\d+)")
    private static let plain = Pattern(n)
}

/// A regular expression whose matches are replaced by what a closure makes of their groups.
struct Pattern: @unchecked Sendable {
    private let regex: NSRegularExpression
    init(_ pattern: String) { regex = try! NSRegularExpression(pattern: pattern) }

    func replace(_ text: String, _ make: ([String?]) -> String) -> String {
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        var result = "", end = 0
        for match in matches {
            result += source.substring(with: NSRange(location: end, length: match.range.location - end))
            result += make((0..<match.numberOfRanges).map {
                let range = match.range(at: $0)
                return range.location == NSNotFound ? nil : source.substring(with: range)
            })
            end = NSMaxRange(match.range)
        }
        return result + source.substring(from: end)
    }

    func ranges(in text: String) -> [NSRange] {
        regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    func matches(in text: String) -> [String] { ranges(in: text).map { (text as NSString).substring(with: $0) } }

    func found(in text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}
