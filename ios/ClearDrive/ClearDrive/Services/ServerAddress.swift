//
//  ServerAddress.swift
//  ClearDrive
//
//  Where the app's server is: the address somebody set on this phone, or the one this build was
//  made with (the CLEARDRIVE_SERVER_URL build setting, through Info.plist).
//

import Foundation

nonisolated enum ServerAddress {
    static let savedKey = "serverURL"
    static let infoKey = "ClearDriveServerURL"

    /// The build's own. Empty when the build was made without one; nothing is made up in its place.
    static func standard(in bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: infoKey) as? String ?? ""
    }

    static func current(defaults: UserDefaults = .standard, bundle: Bundle = .main) -> String {
        defaults.string(forKey: savedKey) ?? standard(in: bundle)
    }
}
