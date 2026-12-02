//
//  BackupLock.swift
//  ClearDrive
//
//  Locks a backup file with a passphrase. The key is PBKDF2-HMAC-SHA256 of the passphrase with a
//  random salt, from the system's CommonCrypto; the file is AES-256-GCM, which also says when
//  anything in it was changed. Nobody can open it without the passphrase, its owner included.
//

import CommonCrypto
import CryptoKit
import Foundation

nonisolated enum BackupLock {
    static let magic = Data("CDLOCK1\n".utf8)
    /// OWASP's figure for PBKDF2-HMAC-SHA256.
    static let rounds = 600_000
    static let shortest = 10
    private static let saltBytes = 16
    private static let longestHeader = 512
    /// What is still opened. Fewer is too weak to have been made here; more would hang the phone.
    private static let readable = 600_000...5_000_000

    enum Problem: Error, Equatable {
        /// The passphrase is wrong, or the file was changed. The two cannot be told apart.
        case notOpened
        case damaged, tooShort
    }

    static func isLocked(_ file: Data) -> Bool { file.starts(with: magic) }

    static func lock(_ data: Data, passphrase: String, rounds: Int = rounds) throws -> Data {
        guard isLongEnough(passphrase) else { throw Problem.tooShort }
        let salt = SymmetricKey(size: .init(bitCount: saltBytes * 8)).withUnsafeBytes { Data($0) }
        let header = magic + Data("pbkdf2-sha256 \(rounds) \(salt.base64EncodedString())\n".utf8)
        let box = try AES.GCM.seal(data, using: SymmetricKey(data: key(passphrase, salt: salt, rounds: rounds)), authenticating: header)
        return header + box.combined!
    }

    static func open(_ file: Data, passphrase: String) throws -> Data {
        guard isLocked(file) else { throw Problem.damaged }
        let afterMagic = file.index(file.startIndex, offsetBy: magic.count)
        guard let newline = file[afterMagic...].prefix(longestHeader).firstIndex(of: 0x0A) else { throw Problem.damaged }
        let parts = String(decoding: file[afterMagic..<newline], as: UTF8.self).split(separator: " ")
        guard parts.count == 3, parts[0] == "pbkdf2-sha256", let rounds = Int(parts[1]), readable.contains(rounds),
              let salt = Data(base64Encoded: String(parts[2])), (16...64).contains(salt.count) else { throw Problem.damaged }
        let header = Data(file[...newline]), body = Data(file[file.index(after: newline)...])
        guard let box = try? AES.GCM.SealedBox(combined: body) else { throw Problem.damaged }
        do {
            return try AES.GCM.open(box, using: SymmetricKey(data: key(passphrase, salt: salt, rounds: rounds)), authenticating: header)
        } catch let problem as Problem { throw problem } catch { throw Problem.notOpened }
    }

    /// Away from the main thread: making the key takes a while on purpose.
    @concurrent
    static func locking(_ data: Data, passphrase: String) async throws -> Data { try lock(data, passphrase: passphrase) }

    @concurrent
    static func opening(_ file: Data, passphrase: String) async throws -> Data { try open(file, passphrase: passphrase) }

    static func isLongEnough(_ passphrase: String) -> Bool { passphrase.count >= shortest }

    /// The same letters typed on another keyboard make the same key.
    static func key(_ passphrase: String, salt: Data, rounds: Int) throws -> Data {
        let text = Array(passphrase.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { salt in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, text.count, salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, out.count)
        }
        guard status == kCCSuccess else { throw Problem.damaged }
        return Data(out)
    }
}
