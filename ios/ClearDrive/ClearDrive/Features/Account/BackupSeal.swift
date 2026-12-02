//
//  BackupSeal.swift
//  ClearDrive
//
//  Locks a backup on the phone before it leaves. AES-256-GCM with a key made here. Whoever holds
//  the file without the key, ClearDrive's server included, has only noise. So does its owner: a
//  lost key cannot be replaced, and the recovery code is that key written out.
//

import CryptoKit
import Foundation

nonisolated enum BackupSeal {
    static let magic = Data("CDSEAL1\n".utf8)
    private static let idBytes = 8

    enum Problem: Error, Equatable {
        /// Locked with a key that is not on this phone.
        case keyMissing(String)
        case damaged, notSealed
        /// A recovery code that is mistyped, or for another backup.
        case codeInvalid, codeForAnother
    }

    static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    /// A name for a key that says nothing about it.
    static func id(of key: Data) -> String {
        SHA256.hash(data: Data("ClearDrive key id".utf8) + key).prefix(idBytes).map { String(format: "%02x", $0) }.joined()
    }

    static func seal(_ data: Data, with key: Data) throws -> Data {
        let header = magic + Data(id(of: key).utf8)
        let box = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: header)
        return header + box.combined!
    }

    /// The id of the key a sealed backup needs.
    static func keyID(of sealed: Data) throws -> String {
        guard sealed.starts(with: magic), sealed.count > magic.count + idBytes * 2 else { throw Problem.notSealed }
        let id = String(decoding: sealed.dropFirst(magic.count).prefix(idBytes * 2), as: UTF8.self)
        guard id.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { throw Problem.notSealed }
        return id
    }

    static func open(_ sealed: Data, with keys: [String: Data]) throws -> Data {
        let id = try keyID(of: sealed)
        // By what the key is, not by the name it is kept under.
        guard let key = keys.values.first(where: { $0.count == 32 && Self.id(of: $0) == id }) else { throw Problem.keyMissing(id) }
        let header = sealed.prefix(magic.count + idBytes * 2)
        do {
            let box = try AES.GCM.SealedBox(combined: sealed.dropFirst(header.count))
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: header)
        } catch { throw Problem.damaged }
    }

    // MARK: Recovery code

    /// No I, L, O or U, so nothing is misread.
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let checkBytes = 3

    /// The key and a check on typing, as 56 letters and digits in groups of four.
    static func recoveryCode(_ key: Data) -> String {
        var out = "", bits = 0, held = 0
        for byte in key + check(key) {
            held = held << 8 | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(letters[held >> bits & 31])
                held &= (1 << bits) - 1
            }
        }
        precondition(bits == 0)
        return stride(from: 0, to: out.count, by: 4).map { start in
            let from = out.index(out.startIndex, offsetBy: start)
            return String(out[from..<out.index(from, offsetBy: 4)])
        }.joined(separator: " ")
    }

    static func key(fromCode code: String) throws -> Data {
        var bytes: [UInt8] = [], bits = 0, held = 0
        for character in code.uppercased() where !character.isWhitespace && character != "-" {
            let letter: Character = switch character {
            case "O": "0"
            case "I", "L": "1"
            default: character
            }
            guard let value = letters.firstIndex(of: letter) else { throw Problem.codeInvalid }
            held = held << 5 | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(held >> bits & 255))
                held &= (1 << bits) - 1
            }
        }
        guard bits == 0, bytes.count == 32 + checkBytes else { throw Problem.codeInvalid }
        let key = Data(bytes.prefix(32))
        guard check(key) == Data(bytes.suffix(checkBytes)) else { throw Problem.codeInvalid }
        return key
    }

    private static func check(_ key: Data) -> Data {
        Data(SHA256.hash(data: Data("ClearDrive recovery code".utf8) + key).prefix(checkBytes))
    }

    // MARK: Nonces

    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// The nonce inside an identity token, read on the phone before the token is sent anywhere.
    static func nonce(inToken token: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var body = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        return Data(base64Encoded: body).flatMap { try? JSONValue.parse($0) }?["nonce"]?.string
    }
}
