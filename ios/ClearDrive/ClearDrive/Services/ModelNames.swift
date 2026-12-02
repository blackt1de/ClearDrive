//
//  ModelNames.swift
//  ClearDrive
//
//  The lookup knows a car by one spelling. People type others: 550i for the 5 Series, F150, ES350,
//  Mazda3. These are the other ways to ask for the same words, tried only when what was typed finds
//  nothing. Spelling only: no fact about a car comes from here, and the person still picks the trim
//  from what the lookup returned.
//
//  Families in model_families.json, with where they were checked.
//

import Foundation

nonisolated enum ModelNames {
    /// Never more than this many extra requests for one car.
    static let limit = 3

    struct Family: Decodable {
        let make: String
        /// Matched against what was typed, with no spaces or punctuation, in lower case.
        let pattern: String
        /// $1 is the pattern's first group, in capitals.
        let model: String
    }

    private struct File: Decodable { let families: [Family] }

    static let families: [Family] = {
        guard let url = Bundle.main.url(forResource: "model_families", withExtension: "json"),
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.families
    }()

    static func key(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Other names to ask for, best first, without the one typed.
    static func alternatives(make: String, model: String, families: [Family] = families) -> [String] {
        let typed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        var bare = typed
        if key(bare).hasPrefix(key(make)), key(bare) != key(make), !key(make).isEmpty {
            bare = dropping(key(make).count, from: bare)
        }
        var found: [String] = []
        for family in families where key(family.make) == key(make) {
            let text = key(bare)
            guard let regex = try? Regex("(?:\(family.pattern))"), let match = try? regex.wholeMatch(in: text) else { continue }
            let group = match.output.count > 1 ? match.output[1].substring.map(String.init) ?? "" : ""
            found.append(family.model.replacingOccurrences(of: "$1", with: group.uppercased()))
        }
        if bare != typed { found.append(bare) }
        let parts = runs(key(bare))
        if parts.count == 2 {
            let letters = parts[0], digits = parts[1]
            if letters.first?.isLetter == true {
                let name = letters.count <= 3 ? letters.uppercased() : letters.capitalized
                found += letters.count == 1 || letters.count == 2 && digits.count == 1 ? ["\(name)-\(digits)", "\(name) \(digits)"] : ["\(name) \(digits)", "\(name)-\(digits)"]
            }
        }
        if bare.contains("-") { found.append(bare.replacingOccurrences(of: "-", with: " ")) }
        var seen: Set<String> = [typed.lowercased()]
        return Array(found.filter { seen.insert($0.lowercased()).inserted }.prefix(limit))
    }

    /// The trims that are what was typed, or all of them when none is.
    static func matching(_ typed: String, in trims: [TrimOption]) -> [TrimOption] {
        let wanted = key(typed)
        let same = trims.filter { !wanted.isEmpty && key($0.name).contains(wanted) }
        return same.isEmpty ? trims : same
    }

    private static func runs(_ text: String) -> [String] {
        var parts: [String] = []
        for character in text {
            if let last = parts.last?.last, last.isNumber == character.isNumber { parts[parts.count - 1].append(character) } else { parts.append(String(character)) }
        }
        return parts
    }

    private static func dropping(_ count: Int, from text: String) -> String {
        var left = count
        return String(text.drop { character in
            if left > 0 {
                if character.isLetter || character.isNumber { left -= 1 }
                return true
            }
            return !(character.isLetter || character.isNumber)
        })
    }
}
