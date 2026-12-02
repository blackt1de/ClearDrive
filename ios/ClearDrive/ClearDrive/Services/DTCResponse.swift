//
//  DTCResponse.swift
//  ClearDrive
//
//  Decodes the adapter's reply to Mode 03 (stored codes) and Mode 07 (pending codes).
//
//  The two reply layouts are told apart by length, so no extra request is needed:
//  - CAN (ISO 15765-4): mode byte, code count, then two bytes per code. Always an even
//    number of bytes. Three or more codes span several frames.
//  - Older protocols: mode byte, then exactly six bytes (three codes, zero padded).
//

import Foundation

enum DTCResponse {
    enum Mode: String {
        case stored = "43"
        case pending = "47"
        case permanent = "4A"

        fileprivate var request: String {
            switch self {
            case .stored: return "03"
            case .pending: return "07"
            case .permanent: return "0A"
            }
        }
    }

    /// The codes reported, or nil when the reply could not be read. Nil is never "no codes".
    static func parse(_ response: String, mode: Mode) -> [String]? {
        var messages: [String] = []
        var declaredLengths: [Int] = []
        var frames: [(index: Int, hex: String)] = []

        let text = response.uppercased()
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "SEARCHING...", with: "")

        for rawLine in text.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
            let line = rawLine.filter { !$0.isWhitespace && $0 != "\0" }
            if line.isEmpty || line.hasPrefix("BUSINIT") || line == mode.request { continue }

            if let match = line.wholeMatch(of: /([0-9A-F]):([0-9A-F]+)/) {
                guard let index = Int(match.1, radix: 16) else { return nil }
                frames.append((index, String(match.2)))
            } else if line.count == 3, let length = Int(line, radix: 16) {
                declaredLengths.append(length)
            } else if line.hasPrefix(mode.rawValue), line.allSatisfy(\.isHexDigit) {
                messages.append(line)
            } else if line == "7F" + mode.request + "78" {
                continue   // the module is still working; its answer follows
            } else {
                return nil   // NO DATA, an adapter error, a refusal, or another command's reply
            }
        }

        var codes: [String] = []
        for message in messages {
            guard let decoded = decodeSingle(message) else { return nil }
            codes += decoded
        }
        if !frames.isEmpty || !declaredLengths.isEmpty {
            guard let message = assemble(frames, lengths: declaredLengths),
                  message.hasPrefix(mode.rawValue),
                  let decoded = decodeCounted(message) else { return nil }
            codes += decoded
        } else if messages.isEmpty {
            return nil
        }

        var seen = Set<String>()
        return codes.filter { seen.insert($0).inserted }
    }

    /// Joins one multi-frame reply. Headers are off, so frames from two modules cannot
    /// be told apart; that is unreadable rather than a guess.
    private static func assemble(_ frames: [(index: Int, hex: String)], lengths: [Int]) -> String? {
        guard lengths.count == 1, let length = lengths.first, !frames.isEmpty else { return nil }
        for (position, frame) in frames.enumerated() where frame.index != position % 16 { return nil }
        let hex = frames.map(\.hex).joined()
        guard hex.count >= length * 2 else { return nil }
        return String(hex.prefix(length * 2))
    }

    private static func decodeSingle(_ message: String) -> [String]? {
        // Seven bytes is the older layout; a CAN reply always has an even number.
        message.count == 14 ? decodePairs(String(message.dropFirst(2))) : decodeCounted(message)
    }

    private static func decodeCounted(_ message: String) -> [String]? {
        guard message.count >= 4, message.count % 4 == 0,
              let count = Int(message.dropFirst(2).prefix(2), radix: 16),
              message.count >= 4 + count * 4 else { return nil }
        return decodePairs(String(message.dropFirst(4).prefix(count * 4)))
    }

    private static func decodePairs(_ hex: String) -> [String]? {
        guard hex.count % 4 == 0 else { return nil }
        let digits = Array(hex)
        return stride(from: 0, to: digits.count, by: 4).compactMap { start in
            let pair = String(digits[start..<start + 4])
            return pair == "0000" ? nil : decode(pair)
        }
    }

    /// Two bytes to a code: system letter, then four digits.
    static func decode(_ pair: String) -> String? {
        guard pair.count == 4, let value = UInt16(pair, radix: 16) else { return nil }
        let system = ["P", "C", "B", "U"][Int(value >> 14)]
        return "\(system)\((value >> 12) & 0x3)\(pair.suffix(3))"
    }
}
