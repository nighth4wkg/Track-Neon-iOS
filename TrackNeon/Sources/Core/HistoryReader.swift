import Foundation

/// Reads the saved workouts on all cores at once, so opening the app stays quick with years of them.
enum HistoryReader {
    /// Only reading the whole list at once may call it unreadable: a part that fails never does.
    static func sessions(from list: Data) throws -> [Session] {
        // More parts than cores: a slow core then never holds up the rest.
        if let parts = parts(of: list, count: ProcessInfo.processInfo.activeProcessorCount * 2), let sessions = read(parts) {
            return sessions
        }
        return try JSONDecoder().decode([Session].self, from: list)
    }

    /// The list cut between workouts into lists of about the same size, or nil when it isn't one whole list.
    static func parts(of list: Data, count: Int) -> [Data]? {
        let list = Data(list)
        guard list.count > 1, list.first == UInt8(ascii: "["), list.last == UInt8(ascii: "]") else { return nil }
        let end = list.count - 1
        let size = max(1, list.count / count)
        var cuts: [Int] = [], next = size, depth = 0, inText = false, closedEarly = false
        list.withUnsafeBytes { bytes in
            var i = 0
            while i <= end {
                switch bytes[i] {
                case UInt8(ascii: "\\") where inText: i += 1
                case UInt8(ascii: "\""): inText.toggle()
                case _ where inText: break
                case UInt8(ascii: "["), UInt8(ascii: "{"): depth += 1
                case UInt8(ascii: "]"), UInt8(ascii: "}"):
                    depth -= 1
                    if depth == 0, i < end { closedEarly = true }
                case UInt8(ascii: ",") where depth == 1 && i >= next:
                    cuts.append(i)
                    next = i + size
                default: break
                }
                i += 1
            }
        }
        guard depth == 0, !inText, !closedEarly else { return nil }
        var start = 1
        return (cuts + [end]).map { cut in
            defer { start = cut + 1 }
            return Data("[".utf8) + list[start..<cut] + Data("]".utf8)
        }
    }

    private static func read(_ parts: [Data]) -> [Session]? {
        var found = [[Session]?](repeating: nil, count: parts.count)
        found.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer // each part writes only its own slot
            DispatchQueue.concurrentPerform(iterations: parts.count) { i in
                slots[i] = try? JSONDecoder().decode([Session].self, from: parts[i])
            }
        }
        var sessions: [Session] = []
        for part in found {
            guard let part else { return nil }
            sessions += part
        }
        return sessions
    }
}
