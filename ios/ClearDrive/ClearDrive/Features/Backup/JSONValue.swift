//
//  JSONValue.swift
//  ClearDrive
//
//  Any JSON, held as it was. Backups are made of this and not of the app's own types, so a field
//  this version has never heard of goes in and out of one unharmed.
//

import Foundation

nonisolated enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), int(Int64), double(Double), string(String)
    case array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let object = try? value.decode([String: JSONValue].self) { self = .object(object) }
        else if let array = try? value.decode([JSONValue].self) { self = .array(array) }
        else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
        else if let int = try? value.decode(Int64.self) { self = .int(int) }
        else { self = .double(try value.decode(Double.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let bool): try value.encode(bool)
        case .int(let int): try value.encode(int)
        case .double(let double): try value.encode(double)
        case .string(let string): try value.encode(string)
        case .array(let array): try value.encode(array)
        case .object(let object): try value.encode(object)
        }
    }

    // MARK: To and from

    static func parse(_ data: Data) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: data) }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    // MARK: Looking inside

    subscript(key: String) -> JSONValue? { object?[key] }
    var object: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
    var array: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }
    /// The record's id, when it has one.
    var id: UUID? { self["id"]?.string.flatMap(UUID.init(uuidString:)) }

    // MARK: Putting two together

    /// What is here, with what is missing filled in from `other`. Nothing here is changed. Two
    /// lists of records with ids become one list with each record once.
    func filled(from other: JSONValue) -> JSONValue {
        switch (self, other) {
        case (.null, _): return other
        case (.object(let mine), .object(let theirs)):
            return .object(mine.merging(theirs) { $0.filled(from: $1) })
        case (.array(let mine), .array(let theirs)):
            if mine.isEmpty { return other }
            guard mine.allSatisfy({ $0.id != nil }), theirs.allSatisfy({ $0.id != nil }) else { return self }
            let known = Set(mine.map(\.id))
            return .array(mine.map { record in theirs.first { $0.id == record.id }.map(record.filled) ?? record }
                          + theirs.filter { !known.contains($0.id) })
        default: return self
        }
    }

    /// What `kept` lost of this: the fields the app's own types did not carry. Nil when nothing.
    func lost(in kept: JSONValue) -> JSONValue? {
        switch (self, kept) {
        case (.object(let whole), .object(let part)):
            let lost: [String: JSONValue] = whole.reduce(into: [:]) { out, field in
                guard let mine = part[field.key] else {
                    if field.value != .null { out[field.key] = field.value }
                    return
                }
                out[field.key] = field.value.lost(in: mine)
            }
            return lost.isEmpty ? nil : .object(lost)
        case (.array(let whole), .array(let part)) where whole.count == part.count:
            let lost = zip(whole, part).map { $0.lost(in: $1) ?? .null }
            return lost.allSatisfy { $0 == .null } ? nil : .array(lost)
        default: return nil
        }
    }

    /// Puts back what `lost(in:)` found, wherever the fields are still missing.
    func regaining(_ lost: JSONValue) -> JSONValue {
        switch (self, lost) {
        case (.object(let mine), .object(let fields)):
            return .object(mine.merging(fields) { $0.regaining($1) })
        case (.array(let mine), .array(let entries)) where mine.count == entries.count:
            return .array(zip(mine, entries).map { $1 == .null ? $0 : $0.regaining($1) })
        default: return self
        }
    }
}
