import Foundation

/// UTF-16 offsets where each line starts, kept up to date edit by edit, so the gutter and
/// Go to Line find line numbers with a binary search instead of counting newlines.
public struct LineIndex: Sendable, Equatable {
    /// Always starts with 0; one entry per line.
    public private(set) var starts: [Int] = [0]

    public init() {}

    public init(_ text: String) {
        starts = Self.lineStarts(in: text.utf16, offset: 0)
    }

    public init(_ text: NSString) {
        starts = [0]
        let length = text.length
        guard length > 0 else { return }
        let chunk = 65_536
        var buffer = [unichar](repeating: 0, count: chunk)
        var location = 0
        starts.reserveCapacity(length / 40)
        while location < length {
            let count = min(chunk, length - location)
            buffer.withUnsafeMutableBufferPointer { ptr in
                text.getCharacters(ptr.baseAddress!, range: NSRange(location: location, length: count))
                for i in 0..<count where ptr[i] == 0x0A { starts.append(location + i + 1) }
            }
            location += count
        }
    }

    public var lineCount: Int { starts.count }

    /// Zero-based line that contains a UTF-16 offset.
    public func line(containing offset: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    public func start(ofLine line: Int) -> Int {
        starts[min(max(line, 0), starts.count - 1)]
    }

    /// Updates the index after `range` (in the old text) was replaced with `replacement`.
    public mutating func replace(range: NSRange, with replacement: String) {
        let delta = replacement.utf16.count - range.length
        let end = range.location + range.length
        // Line starts inside the replaced text go away; those after it move by delta.
        let firstRemoved = firstIndex(greaterThan: range.location)
        let firstKept = firstIndex(greaterThan: end)
        let added = Self.lineStarts(in: replacement.utf16, offset: range.location).dropFirst()
        if delta != 0 {
            for i in firstKept..<starts.count { starts[i] += delta }
        }
        starts.replaceSubrange(firstRemoved..<firstKept, with: added)
    }

    private func firstIndex(greaterThan offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] > offset { high = mid } else { low = mid + 1 }
        }
        return low
    }

    /// [offset, and offset + i + 1 for every newline].
    private static func lineStarts(in utf16: String.UTF16View, offset: Int) -> [Int] {
        var result = [offset]
        var i = offset
        for unit in utf16 {
            i += 1
            if unit == 0x0A { result.append(i) }
        }
        return result
    }
}
