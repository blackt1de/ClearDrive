//
//  SectionSource.swift
//  ClearDrive
//
//  What the app can honestly say about where a section of the server's text came from. The
//  server sends sources for a whole scan and for each code definition, and none for a section.
//

import Foundation

nonisolated enum SectionSource {
    /// Under Known issues and Owner reports.
    static let none = "Written by ClearDrive's server for this scan. No source came with it, so check it with a mechanic before relying on it."
}
