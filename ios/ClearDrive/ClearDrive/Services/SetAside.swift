//
//  SetAside.swift
//  ClearDrive
//
//  Saved data that could not be read is never deleted and never saved over. Its bytes are put
//  under a dated name of their own, whatever can be read of it is kept in use, and the person
//  is told.
//

import Foundation

/// One set of saved bytes that could not be read, kept as they were.
nonisolated struct SetAsideCopy: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case garage, history, notMine, logbook, advanced, restored, recalls

        /// What was in it, in the middle of a sentence.
        var name: String {
            switch self {
            case .garage: "your cars"
            case .history: "your scans"
            case .notMine: "the cars you said are not yours"
            case .logbook: "your logbook"
            case .advanced: "the readings kept with a scan"
            case .restored: "extra details from a restored backup"
            case .recalls: "a saved recall list"
            }
        }
    }

    /// The name it is kept under: a settings key or a file's path.
    let id: String
    let kind: Kind
    let date: Date
    /// How many of its records can be read and are in use. Nil when it is not a list of records.
    var found: Int?
    /// How many cannot. Nil when even that cannot be told.
    var lost: Int?

    var title: String { "Some of \(kind.name) could not be read" }

    /// What happened to it, in words.
    var detail: String {
        let day = date.formatted(date: .abbreviated, time: .shortened)
        let kept = "Set aside \(day). Nothing was deleted."
        guard let found, found > 0 else { return kept }
        let rest = lost.map { "\($0) could not" } ?? "the rest could not"
        return "\(found) could be read and \(found == 1 ? "is" : "are") still here; \(rest). \(kept)"
    }
}

// MARK: - Under a settings key

/// Copies kept beside the data they came from, under `setAside.<kind>.<date>`.
nonisolated enum SetAsideKeys {
    static let prefix = "setAside."
    static let seenKey = "setAsideSeen"

    static func key(_ kind: SetAsideCopy.Kind, _ date: Date, _ number: Int = 1) -> String {
        "\(prefix)\(kind.rawValue).\(date.formatted(.iso8601))" + (number > 1 ? "#\(number)" : "")
    }

    /// Keeps a value exactly as it is under a key nothing else has. Nil when it did not stay, so
    /// the caller must leave the original alone.
    static func keep(_ value: Any, _ kind: SetAsideCopy.Kind, in defaults: UserDefaults, now: Date = .now) -> String? {
        // The same bytes are kept once.
        for old in keys(kind, in: defaults) where (defaults.object(forKey: old) as? NSObject)?.isEqual(value) == true { return old }
        var number = 1
        while defaults.object(forKey: key(kind, now, number)) != nil { number += 1 }
        let key = key(kind, now, number)
        defaults.set(value, forKey: key)
        guard (defaults.object(forKey: key) as? NSObject)?.isEqual(value) == true else { return nil }
        return key
    }

    /// Oldest first.
    static func keys(_ kind: SetAsideCopy.Kind? = nil, in defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix + (kind.map { $0.rawValue + "." } ?? "")) }.sorted()
    }

    static func parse(_ key: String) -> (kind: SetAsideCopy.Kind, date: Date)? {
        let parts = key.split(separator: ".", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] + "." == prefix, let kind = SetAsideCopy.Kind(rawValue: parts[1]),
              let date = try? Date(String(parts[2].prefix { $0 != "#" }), strategy: .iso8601) else { return nil }
        return (kind, date)
    }

    static func removeAll(in defaults: UserDefaults) {
        for key in keys(in: defaults) { defaults.removeObject(forKey: key) }
        defaults.removeObject(forKey: seenKey)
    }
}

// MARK: - As a file

/// An unreadable file, moved beside where it was under a dated name.
nonisolated enum SetAsideFile {
    /// Between a file's own name and the date.
    static let mark = "-unreadable-"

    /// Moves the file. Throws, leaving it where it was, when it cannot; the caller must then not
    /// write there.
    @discardableResult
    static func move(_ file: URL, now: Date = .now, files: FileManager = .default) throws -> URL {
        let folder = file.deletingLastPathComponent(), name = file.deletingPathExtension().lastPathComponent
        let stamp = String(Int(now.timeIntervalSince1970))
        var number = 1
        var place: URL
        repeat {
            // Not ".json": nothing that lists a feature's own files takes it for one.
            place = folder.appending(path: name + mark + stamp + (number > 1 ? "-\(number)" : "") + ".kept", directoryHint: .notDirectory)
            number += 1
        } while files.fileExists(atPath: place.path)
        try files.moveItem(at: file, to: place)
        return place
    }

    static func isOne(_ name: String) -> Bool { name.contains(mark) }

    static func copies(_ kind: SetAsideCopy.Kind, in folder: URL) -> [SetAsideCopy] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter(isOne).sorted().map { name in
            let stamp = name.range(of: mark, options: .backwards).flatMap { Double(name[$0.upperBound...].prefix { $0.isNumber }) }
            return SetAsideCopy(id: folder.appending(path: name).path, kind: kind, date: stamp.map(Date.init(timeIntervalSince1970:)) ?? .distantPast)
        }
    }

    static func removeAll(in folder: URL) throws {
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) where isOne(name) {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}

// MARK: - Reading what can be read

enum Salvage {
    struct Found<Record> {
        var records: [Record] = []
        /// How many could not be read. Nil when the list was cut off, or is not a list at all.
        var lost: Int?
        /// Some records were read with a part of them left out.
        var isPartial = false
        var isWhole: Bool { lost == 0 && !isPartial }
        /// For the person. No count when nothing could be made of it.
        var counts: (Int?, Int?) { (records.isEmpty && lost == nil ? nil : records.count, lost) }
    }

    /// Each record of a JSON list on its own. `repair` gets a record that did not read as it is.
    static func records<Record: Decodable>(_ type: Record.Type, in data: Data, repair: (Data) -> Record? = { _ in nil }) -> Found<Record> {
        guard let list = elements(of: data) else { return Found() }
        var out = Found<Record>(), lost = 0
        for item in list.items {
            if let record = try? JSONDecoder().decode(Record.self, from: item) { out.records.append(record) }
            else if let record = repair(item) { out.records.append(record); out.isPartial = true }
            else { lost += 1 }
        }
        // A list that was cut off could have had any number more.
        out.lost = list.isClosed ? lost : nil
        return out
    }

    /// A JSON list cut into its elements' own bytes. An element that is cut off at the end is
    /// left out, and the list is then not closed. Nil when the data is not a list.
    nonisolated static func elements(of data: Data) -> (items: [Data], isClosed: Bool)? {
        let bytes = [UInt8](data)
        func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 }
        guard var index = bytes.firstIndex(where: { !isSpace($0) }), bytes[index] == UInt8(ascii: "[") else { return nil }
        index += 1
        var items: [Data] = [], start = index, depth = 0, inString = false, isEscaped = false
        func add(_ end: Int) {
            let item = bytes[start..<end]
            if item.contains(where: { !isSpace($0) }) { items.append(Data(item)) }
        }
        while index < bytes.count {
            let byte = bytes[index]
            if inString {
                if isEscaped { isEscaped = false }
                else if byte == UInt8(ascii: "\\") { isEscaped = true }
                else if byte == UInt8(ascii: "\"") { inString = false }
            } else {
                switch byte {
                case UInt8(ascii: "\""): inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"): depth -= 1
                case UInt8(ascii: "]"):
                    if depth == 0 { add(index); return (items, true) }
                    depth -= 1
                case UInt8(ascii: ","):
                    if depth == 0 { add(index); start = index + 1 }
                default: break
                }
            }
            index += 1
        }
        return (items, false)
    }
}

extension SavedVehicle {
    /// A car whose record did not read, without the parts of it that stopped it. Nil when the car
    /// itself cannot be read. Nothing is filled in.
    static func repaired(_ data: Data) -> SavedVehicle? {
        guard var fields = (try? JSONValue.parse(data))?.object else { return nil }
        func reads<Value: Decodable>(_ type: Value.Type, _ value: JSONValue) -> Bool {
            (try? value.data()).map { (try? JSONDecoder().decode(Value.self, from: $0)) != nil } ?? false
        }
        func keep<Value: Decodable>(_ key: String, _ type: Value.Type) {
            if let value = fields[key], value != .null, !reads(type, value) { fields[key] = nil }
        }
        func keepEach<Value: Decodable>(_ key: String, _ type: Value.Type) {
            guard let value = fields[key], value != .null else { return }
            fields[key] = value.array.map { .array($0.filter { reads(type, $0) }) }
        }
        keep("imageURL", String.self)
        keep("trimId", String.self)
        keep("lastScanResult", ScanResult.self)
        keep("currentMileage", Double.self)
        keep("lastOilChangeDate", Date.self)
        keep("lastOilChangeMileage", Double.self)
        keepEach("serviceHistory", ServiceRecord.self)
        keepEach("codeClears", CodeClear.self)
        if let intervals = fields["serviceIntervals"], intervals != .null {
            fields["serviceIntervals"] = intervals.object.map { .object($0.filter { reads(ServiceInterval.self, $0.value) }) }
        }
        guard let clean = try? JSONValue.object(fields).data() else { return nil }
        return try? JSONDecoder().decode(SavedVehicle.self, from: clean)
    }

    /// This car, with what only `other` has filled in. Nothing here changes.
    func filled(from other: SavedVehicle) -> SavedVehicle {
        guard let mine = try? JSONValue.parse(JSONEncoder().encode(self)), let theirs = try? JSONValue.parse(JSONEncoder().encode(other)),
              let joined = try? mine.filled(from: theirs).data() else { return self }
        return (try? JSONDecoder().decode(SavedVehicle.self, from: joined)) ?? self
    }
}
