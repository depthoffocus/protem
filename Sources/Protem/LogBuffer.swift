import Foundation

/// A single complete line of log output.
///
/// `id` is a sequence number assigned when the line is committed. It is
/// unique for the buffer's lifetime and survives `reset()`, so a
/// consumer can diff appends by id.
struct LogLine: Identifiable, Equatable {
    let id: Int
    /// The line's text, without its trailing newline.
    let text: String
}

/// Line-oriented storage for log content: the source of truth that the
/// viewer renders. Raw bytes are split into complete lines on append;
/// the in-progress trailing line — and any incomplete UTF-8 character
/// at the very end — is held back until the next append, or committed
/// by `flushPartial()`.
///
/// Not thread-safe; use from a single thread (the main thread).
final class LogBuffer {
    private(set) var lines: [LogLine] = []
    /// Bytes of the in-progress trailing line.
    private var pending = Data()
    /// Sequence number for the next line. Deliberately not reset by
    /// `reset()`, so ids remain unique across resets.
    private var nextID = 0

    var isEmpty: Bool { lines.isEmpty && pending.isEmpty }
    var firstID: Int? { lines.first?.id }
    var lastID: Int? { lines.last?.id }

    /// The text of the in-progress trailing line (decoded lossily), or
    /// empty when there is none.
    var pendingPartial: String {
        String(decoding: pending, as: UTF8.self)
    }

    /// All committed lines, each terminated by a newline.
    var committedText: String {
        var text = ""
        for line in lines {
            text += line.text
            text += "\n"
        }
        return text
    }

    /// Appends raw log bytes. Complete lines (those ending in a
    /// newline) are committed; the trailing partial line — and any
    /// incomplete UTF-8 character at the very end — is held back until
    /// the next append, so a character split across reads is not
    /// decoded as two replacement characters.
    func append(_ data: Data) {
        pending.append(data)
        let buffer = pending
        pending = Data()

        let decodableEnd = Self.completePrefixEnd(buffer)
        guard decodableEnd > 0 else {
            pending = buffer
            return
        }

        // A newline cannot occur inside a multi-byte UTF-8 sequence, so
        // scanning the raw bytes is safe.
        var lastNewline = -1
        for i in (0..<decodableEnd).reversed()
        where buffer[buffer.startIndex + i] == 0x0A {
            lastNewline = i
            break
        }
        guard lastNewline >= 0 else {
            // No newline yet: everything stays in progress.
            pending = buffer
            return
        }

        // Everything after the last newline (including any held-back
        // bytes) becomes the new in-progress line.
        pending = Data(buffer.suffix(from: buffer.startIndex + lastNewline + 1))

        let text = String(decoding: buffer.prefix(lastNewline + 1), as: UTF8.self)
        for part in text.split(separator: "\n", omittingEmptySubsequences: false).dropLast() {
            lines.append(LogLine(id: nextID, text: String(part)))
            nextID += 1
        }
    }

    /// Commits the in-progress trailing line, if any — for example when
    /// a run ends and no final newline arrived. Returns whether a line
    /// was committed.
    @discardableResult
    func flushPartial() -> Bool {
        guard !pending.isEmpty else { return false }
        let bytes = pending
        pending = Data()
        lines.append(LogLine(id: nextID, text: String(decoding: bytes, as: UTF8.self)))
        nextID += 1
        return true
    }

    /// Commits a line directly (e.g. a UI marker such as the rotation
    /// separator), bypassing the byte-splitting path.
    func appendLine(_ text: String) {
        lines.append(LogLine(id: nextID, text: text))
        nextID += 1
    }

    /// Replaces all content with `data` as a fresh log tail: everything
    /// before the first newline is dropped, since the tail may begin
    /// mid-line.
    func loadInitial(_ data: Data) {
        reset()
        guard let firstNewline = data.firstIndex(of: 0x0A) else {
            pending = data
            return
        }
        let rest = data[data.index(after: firstNewline)...]
        if !rest.isEmpty {
            append(Data(rest))
        }
    }

    /// Clears all content. Sequence numbers keep counting, so line ids
    /// remain unique across resets.
    func reset() {
        lines.removeAll(keepingCapacity: true)
        pending = Data()
    }

    /// Drops the oldest lines beyond `keepLast`.
    func trim(keepLast: Int) {
        guard lines.count > keepLast else { return }
        lines.removeFirst(lines.count - keepLast)
    }

    // MARK: - UTF-8 boundary

    /// The end offset of the longest prefix of `data` ending on a
    /// complete UTF-8 character boundary. Any bytes after it (at most
    /// three) form an incomplete character.
    ///
    /// Malformed bytes are left in the prefix so lossy decoding degrades
    /// them to replacement characters, as before.
    private static func completePrefixEnd(_ data: Data) -> Int {
        let n = data.count
        guard n > 0 else { return 0 }
        // Count the trailing run of continuation bytes; only the last
        // three can belong to an incomplete character.
        var c = 0
        while c < 3, c < n, isContinuation(data[data.startIndex + n - 1 - c]) {
            c += 1
        }
        if c == 0 {
            // Last byte is not a continuation byte. A lead byte with no
            // continuation bytes is an incomplete character.
            return leadByteLength(data[data.startIndex + n - 1]) == nil ? n : n - 1
        }
        if c < n {
            let leadIndex = n - 1 - c
            if let need = leadByteLength(data[data.startIndex + leadIndex]),
               c + 1 < need {
                return leadIndex
            }
        }
        return n
    }

    private static func isContinuation(_ byte: UInt8) -> Bool {
        byte & 0b1100_0000 == 0b1000_0000
    }

    /// The total byte length of the UTF-8 character a lead byte starts,
    /// or nil if the byte is not a lead byte.
    private static func leadByteLength(_ byte: UInt8) -> Int? {
        switch byte {
        case 0b1100_0000...0b1101_1111:
            return 2
        case 0b1110_0000...0b1110_1111:
            return 3
        case 0b1111_0000...0b1111_0111:
            return 4
        default:
            return nil
        }
    }
}
