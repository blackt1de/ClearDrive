//
//  OBDReply.swift
//  ClearDrive
//

import Foundation

/// An adapter reply split into the messages the car sent. Headers are off.
enum OBDReply: Equatable {
    case messages([[UInt8]])
    /// The car has nothing for this request.
    case notSupported
    case unreadable

    /// `expecting` is the reply's first bytes, for example [0x41, 0x0C].
    static func parse(_ response: String, expecting prefix: [UInt8], request: String) -> OBDReply {
        var messages: [[UInt8]] = []
        var lengths: [Int] = []
        var frames: [(index: Int, hex: String)] = []

        let text = response.uppercased()
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "SEARCHING...", with: "")

        for rawLine in text.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
            let line = rawLine.filter { !$0.isWhitespace && $0 != "\0" }
            if line.isEmpty || line.hasPrefix("BUSINIT") || line == request { continue }

            if line == "NODATA" { return messages.isEmpty && frames.isEmpty ? .notSupported : .unreadable }
            if let match = line.wholeMatch(of: /([0-9A-F]):([0-9A-F]+)/) {
                guard let index = Int(match.1, radix: 16) else { return .unreadable }
                frames.append((index, String(match.2)))
            } else if line.count == 3, let length = Int(line, radix: 16) {
                lengths.append(length)
            } else if line.hasPrefix("7F"), line.count == 6 {
                continue   // one module declined or is still working
            } else if let bytes = bytes(line), bytes.starts(with: prefix) {
                messages.append(bytes)
            } else {
                return .unreadable
            }
        }

        if !frames.isEmpty || !lengths.isEmpty {
            // Two modules' frames cannot be told apart without headers.
            guard lengths.count == 1, let length = lengths.first, !frames.isEmpty else { return .unreadable }
            for (position, frame) in frames.enumerated() where frame.index != position % 16 { return .unreadable }
            guard let all = bytes(frames.map(\.hex).joined()), all.count >= length,
                  all.starts(with: prefix) else { return .unreadable }
            messages.append(Array(all.prefix(length)))
        }
        return messages.isEmpty ? .notSupported : .messages(messages)
    }

    static func bytes(_ hex: String) -> [UInt8]? {
        guard hex.count % 2 == 0, !hex.isEmpty else { return nil }
        let digits = Array(hex)
        var out: [UInt8] = []
        for start in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(digits[start...start + 1]), radix: 16) else { return nil }
            out.append(byte)
        }
        return out
    }
}
