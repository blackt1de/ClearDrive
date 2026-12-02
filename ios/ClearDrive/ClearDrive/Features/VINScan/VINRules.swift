//
//  VINRules.swift
//  ClearDrive
//
//  What a VIN is, by the published rules (ISO 3779 and the US federal rule 49 CFR 565):
//  17 characters, letters and digits, never I, O or Q. In North America (first character 1 to 5)
//  the ninth character is a check digit worked out from the other sixteen. Elsewhere the check
//  digit is not required, so it is not checked and the person is told so.
//
//  Nothing here changes a character. A misread character is pointed out and offered as a choice.
//

import Foundation

nonisolated enum VINRules {
    static let length = 17
    /// The characters a VIN can contain. I, O and Q are left out on purpose.
    static let allowed: Set<Character> = Set("ABCDEFGHJKLMNPRSTUVWXYZ0123456789")

    /// Capitals, with spaces, line breaks and dashes taken out (a VIN is often printed in groups).
    /// Any other character stays, so it can be pointed out and not silently dropped.
    static func normalize(_ raw: String) -> String {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2212}"))
        return String(String.UnicodeScalarView(raw.uppercased().unicodeScalars.filter { !separators.contains($0) }))
    }

    /// First character 1 to 5: United States, Canada and Mexico.
    static func isNorthAmerican(_ vin: String) -> Bool {
        guard let first = vin.first else { return false }
        return "12345".contains(first)
    }

    private static let values: [Character: Int] = {
        var table: [Character: Int] = [:]
        for digit in 0...9 { table[Character(String(digit))] = digit }
        let letters: [(String, [Int])] = [
            ("ABCDEFGH", [1, 2, 3, 4, 5, 6, 7, 8]),
            ("JKLMN", [1, 2, 3, 4, 5]),
            ("P", [7]), ("R", [9]),
            ("STUVWXYZ", [2, 3, 4, 5, 6, 7, 8, 9]),
        ]
        for (chars, numbers) in letters {
            for (character, number) in zip(chars, numbers) { table[character] = number }
        }
        return table
    }()

    private static let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]

    /// The check digit the other sixteen characters call for ("X" for ten). Nil unless the text is
    /// 17 allowed characters.
    static func checkDigit(of vin: String) -> Character? {
        let characters = Array(vin)
        guard characters.count == length else { return nil }
        var sum = 0
        for (character, weight) in zip(characters, weights) {
            guard let value = values[character] else { return nil }
            sum += value * weight
        }
        let remainder = sum % 11
        return remainder == 10 ? "X" : Character(String(remainder))
    }

    /// Letters and digits that get mixed up when a camera reads them.
    static let lookAlikes: [Character: [Character]] = [
        "0": ["D"], "D": ["0"], "5": ["S"], "S": ["5"], "8": ["B"], "B": ["8"],
        "2": ["Z"], "Z": ["2"], "6": ["G"], "G": ["6"], "U": ["V"], "V": ["U"],
    ]

    /// What a VIN never contains, and the digit it is most likely to be.
    static let neverInVIN: [Character: Character] = ["I": "1", "O": "0", "Q": "0"]

    // MARK: Judging a text

    struct Substitution: Equatable, Sendable {
        /// Zero-based.
        let index: Int
        let from: Character
        let to: Character

        /// Characters counted from one, the way a person counts.
        var position: Int { index + 1 }
    }

    struct LetterIssue: Equatable, Sendable {
        let index: Int
        let found: Character
        /// The likely intended character, offered as a choice and never applied alone. Nil when the
        /// character is not a letter or digit at all.
        let probably: Character?
        var position: Int { index + 1 }
    }

    enum CheckDigitState: String, Codable, Equatable, Sendable {
        /// North American VIN, check digit matches.
        case verified
        /// Not a North American VIN: the check digit is not required, so it was not checked.
        case notCheckedOutsideNorthAmerica
        /// North American VIN whose check digit does not match; the person chose to use it anyway.
        case mismatchAcceptedByPerson
    }

    enum Status: Equatable, Sendable {
        case empty
        case tooShort(Int)
        case tooLong(Int)
        /// A character that cannot be in a VIN: I, O, Q, or something that is not a letter or digit.
        case badCharacters([LetterIssue])
        /// All 17 characters are allowed but the check digit does not match.
        case checkDigitMismatch(expected: Character, found: Character, alternatives: [Substitution])
        case accepted(CheckDigitState)

        var isAccepted: Bool { if case .accepted = self { true } else { false } }
    }

    /// Judges a text exactly as it is (apart from case and separators, which `normalize` removes).
    static func judge(_ raw: String) -> (text: String, status: Status) {
        let text = normalize(raw)
        guard !text.isEmpty else { return (text, .empty) }
        if text.count < length { return (text, .tooShort(text.count)) }
        if text.count > length { return (text, .tooLong(text.count)) }

        var issues: [LetterIssue] = []
        for (index, character) in text.enumerated() where !allowed.contains(character) {
            issues.append(LetterIssue(index: index, found: character, probably: neverInVIN[character]))
        }
        guard issues.isEmpty else { return (text, .badCharacters(issues)) }

        guard isNorthAmerican(text) else { return (text, .accepted(.notCheckedOutsideNorthAmerica)) }
        let characters = Array(text)
        let expected = checkDigit(of: text)!
        if characters[8] == expected { return (text, .accepted(.verified)) }
        return (text, .checkDigitMismatch(expected: expected, found: characters[8],
                                          alternatives: alternatives(for: text)))
    }

    /// Single look-alike swaps that would make the check digit match, for the person to choose from.
    static func alternatives(for text: String) -> [Substitution] {
        let characters = Array(text)
        guard characters.count == length else { return [] }
        var found: [Substitution] = []
        for (index, character) in characters.enumerated() {
            for other in lookAlikes[character] ?? [] {
                var changed = characters
                changed[index] = other
                let candidate = String(changed)
                if isNorthAmerican(candidate), checkDigit(of: candidate) == changed[8] {
                    found.append(Substitution(index: index, from: character, to: other))
                }
            }
        }
        return found
    }

    /// The text with one character changed, only when asked for.
    static func replacing(_ text: String, at index: Int, with character: Character) -> String {
        var characters = Array(text)
        guard characters.indices.contains(index) else { return text }
        characters[index] = character
        return String(characters)
    }

    /// 3 + 5 + 1 + 8, the way a VIN is built: maker, car, check digit, and the one car.
    static func grouped(_ text: String) -> [String] {
        let characters = Array(text)
        guard characters.count == length else { return [text] }
        func part(_ range: Range<Int>) -> String { String(characters[range]) }
        return [part(0..<3), part(3..<8), part(8..<9), part(9..<17)]
    }
}
