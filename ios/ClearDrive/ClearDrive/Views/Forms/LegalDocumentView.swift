//
//  LegalDocumentView.swift
//  ClearDrive
//
//  The Privacy Policy and Terms of Service are web pages. A row that opens one says so, and the
//  phone's own browser shows it over the app. With no connection, or when the site does not
//  answer, a page like the app's others says why and tries again.
//

import Network
import SafariServices
import SwiftUI

/// One of the app's pages on the web.
enum LegalDocument: String, Identifiable, CaseIterable {
    case privacy, terms

    var id: Self { self }

    var title: String {
        switch self {
        case .privacy: "Privacy Policy"
        case .terms: "Terms of Service"
        }
    }

    var url: URL {
        switch self {
        case .privacy: AppLinks.privacy
        case .terms: AppLinks.terms
        }
    }
}

/// Why a page is not there.
enum LegalPageProblem: Equatable {
    case offline, failed

    var title: String {
        switch self {
        case .offline: "You are offline"
        case .failed: "The page did not open"
        }
    }

    var message: String {
        switch self {
        case .offline: "This page is on the web. Connect to the internet, then try again."
        case .failed: "The website did not answer. Wait a moment, then try again."
        }
    }
}

/// Whether the phone has a way to the internet right now.
nonisolated enum Connection {
    static func isThere() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        // The first answer is the state as it is.
        for await path in monitor { return path.status != .unsatisfied }
        return true
    }
}

/// How the opening of one page is going. The browser is only there while there is a connection.
@MainActor
@Observable
final class LegalOpening {
    enum Phase: Equatable { case checking, open, failed(LegalPageProblem) }

    private(set) var phase = Phase.checking
    /// How many times it has been asked for.
    private(set) var tries = 0
    @ObservationIgnored private let isOnline: () async -> Bool

    nonisolated deinit {}

    /// With a phase it shows that, and checks nothing until it is asked to try again.
    init(showing phase: Phase? = nil, isOnline: @escaping () async -> Bool = Connection.isThere) {
        self.isOnline = isOnline
        if let phase {
            self.phase = phase
            tries = 1
        }
    }

    /// The first time only, however often it is drawn.
    func start() async {
        guard tries == 0 else { return }
        await check()
    }

    func tryAgain() async {
        guard case .failed = phase else { return }
        await check()
    }

    /// What the browser says of its first load.
    func loaded(_ success: Bool) {
        guard phase == .open, !success else { return }
        phase = .failed(.failed)
    }

    private func check() async {
        tries += 1
        phase = .checking
        let there = await isOnline()
        phase = there ? .open : .failed(.offline)
    }
}

/// The phone's own browser.
private struct BrowserSheet: UIViewControllerRepresentable {
    let url: URL
    let loaded: (Bool) -> Void
    let close: () -> Void

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        var sheet: BrowserSheet
        init(_ sheet: BrowserSheet) { self.sheet = sheet }
        nonisolated deinit {}

        func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad didLoadSuccessfully: Bool) {
            sheet.loaded(didLoadSuccessfully)
        }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { sheet.close() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url: url)
        browser.delegate = context.coordinator
        browser.dismissButtonStyle = .done
        // Its bars are as dark as the app in both of the phone's appearances.
        browser.overrideUserInterfaceStyle = .dark
        return browser
    }

    func updateUIViewController(_ browser: SFSafariViewController, context: Context) { context.coordinator.sheet = self }
}

/// A web page over the app, or why it is not there.
struct LegalSheet: View {
    let title: String
    let url: URL
    @State private var opening: LegalOpening
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(_ document: LegalDocument, opening: LegalOpening? = nil) {
        self.init(title: document.title, url: document.url, opening: opening)
    }

    init(title: String, url: URL, opening: LegalOpening? = nil) {
        self.title = title
        self.url = url
        _opening = State(initialValue: opening ?? LegalOpening())
    }

    var body: some View {
        Group {
            if opening.phase == .open {
                BrowserSheet(url: url, loaded: opening.loaded) { dismiss() }
                    .ignoresSafeArea()
            } else {
                NavigationStack {
                    FormPage(title, surface: Palette.surface, light: 0) { words }
                }
                .sheetRoot()
            }
        }
        .appSheet()
        .task { await opening.start() }
    }

    @ViewBuilder private var words: some View {
        if case .failed(let problem) = opening.phase {
            VStack(alignment: .leading, spacing: 6) {
                Prose(problem.title, .name).accessibilityAddTraits(.isHeader)
                Prose(problem.message).foregroundStyle(Palette.subtext)
                Button("Try again") { Task { await opening.tryAgain() } }
                    .buttonStyle(MainButtonStyle())
                    .accessibilityIdentifier("legal.again")
                    .padding(.top, 16)
                LinkButton("Open it in your browser") { openURL(url) }
                if url == AppLinks.privacy {
                    Prose("What stays on this phone and what is sent is also written out under Your privacy, which needs no connection.", .label)
                        .foregroundStyle(Palette.subtext)
                        .padding(.top, 4)
                }
            }
            .padding(.top, 14)
        } else {
            HStack(spacing: 12) {
                ProgressView().tint(Palette.ink)
                Prose("Opening the web page")
            }
            .padding(.top, 14)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A row that opens a web page over the app, and says that it does.
struct LegalRow: View {
    let document: LegalDocument
    var title: String?
    var detail = "Opens a web page"
    @State private var isShown = false

    init(_ document: LegalDocument, title: String? = nil, detail: String = "Opens a web page") {
        self.document = document
        self.title = title
        self.detail = detail
    }

    var body: some View {
        Button { isShown = true } label: {
            FormRow(title ?? document.title, detail: detail) {
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(Palette.link)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(RowPress(feedback: .row))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("legal.\(document.rawValue)")
        .sheet(isPresented: $isShown) { LegalSheet(document) }
    }
}

/// Where the app's outside pages and the support address live.
nonisolated enum AppLinks {
    static let supportEmail = "support@cleardriveapp.com"
    static let privacy = URL(string: "https://app.termly.io/policy-viewer/policy.html?policyUUID=77ebe3fd-30c3-42f8-a4f8-e3aaa220edd7")!
    static let terms = URL(string: "https://app.termly.io/policy-viewer/policy.html?policyUUID=c9d35c75-d9c6-4418-9114-98224bd9445b")!
}

/// Contact support: open a new email, or, when the phone cannot, copy the address.
enum SupportContact {
    /// True when the address was copied instead of opened.
    @discardableResult
    static func perform(canOpen: (URL) -> Bool = { UIApplication.shared.canOpenURL($0) },
                        open: (URL) -> Void = { UIApplication.shared.open($0) },
                        copy: (String) -> Void = { UIPasteboard.general.string = $0 }) -> Bool {
        if let url = URL(string: "mailto:\(AppLinks.supportEmail)"), canOpen(url) {
            open(url)
            return false
        }
        copy(AppLinks.supportEmail)
        return true
    }
}
