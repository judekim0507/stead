// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case general, appearance, search, privacy, history, bookmarks, downloads, sites, passwords, autofill, extensions, system, about
    /// Reached from About, not the sidebar.
    case experiments
    /// Every space, and making one.
    case spaces
    /// One space: its name and color, and the settings of its data (its
    /// profile's), reached from Spaces. The raw value is what Chromium asks
    /// for.
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .search: "Search"
        case .privacy: "Privacy & Security"
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .downloads: "Downloads"
        case .sites: "Websites"
        case .passwords: "Passwords"
        case .autofill: "Autofill"
        case .extensions: "Extensions"
        case .system: "System"
        case .about: "About Stead"
        case .experiments: "Experiments"
        case .spaces: "Spaces"
        case .profile: "Space"
        }
    }

    /// Pages about one space's data, reached from its page; the rest are
    /// the same for every space.
    var perProfile: Bool {
        switch self {
        case .profile, .privacy, .sites, .passwords, .autofill, .extensions, .history, .bookmarks, .downloads:
            true
        default:
            false
        }
    }

    /// The sidebar's shorter name.
    var label: String {
        switch self {
        case .privacy: "Privacy"
        case .about: "About"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "textformat.size"
        case .search: "magnifyingglass"
        case .privacy: "hand.raised.fill"
        case .history: "clock.arrow.circlepath"
        case .bookmarks: "bookmark.fill"
        case .downloads: "arrow.down.circle.fill"
        case .sites: "globe"
        case .passwords: "key.fill"
        case .autofill: "creditcard.fill"
        case .extensions: "puzzlepiece.extension.fill"
        case .system: "cpu"
        case .about: "info"
        case .experiments: "flask.fill"
        case .spaces: "rectangle.stack.fill"
        case .profile: "square.fill"
        }
    }

    /// What a search in the sidebar finds the page by, besides its name.
    var keywords: [String] {
        switch self {
        case .general:
            ["default browser", "startup", "launch", "restore", "pages", "downloads", "folder",
             "quit", "open files", "import", "bookmarks", "other browsers", "chrome", "arc",
             "languages", "spell check", "spelling"]
        case .appearance:
            ["zoom", "zoomed sites", "font", "text size", "minimum", "serif", "monospace", "typeface",
             "accessibility", "focus", "highlight", "caret", "text cursor", "dark mode", "light mode",
             "theme", "look", "new tab", "background", "wallpaper", "most visited", "tiles"]
        case .search:
            ["search engine", "google", "duckduckgo", "suggestions", "site search", "keyword",
             "shortcut", "tab", "search engine collection"]
        case .privacy:
            ["cookies", "tracking", "https", "secure", "do not track", "dns", "doh", "clear",
             "history", "cache", "browsing data", "certificates", "keychain", "preload",
             "prefetch", "security key", "yubikey", "fido", "pin", "fingerprint", "passkey",
             "fingerprinting", "canvas", "webgl", "referrer", "client hints", "punycode",
             "certificate transparency", "flags", "clear on exit", "old history", "privacy guide"]
        case .history:
            ["history", "visited", "pages", "recent", "back", "forget"]
        case .bookmarks:
            ["bookmarks", "favorites", "saved pages", "folders", "bookmark manager"]
        case .downloads:
            ["downloads", "files", "saved", "finder", "progress", "pause", "resume"]
        case .sites:
            ["permissions", "site settings", "location", "camera", "microphone", "notifications",
             "javascript", "images", "pop-ups", "popups", "sound", "clipboard", "usb", "bluetooth",
             "midi", "ads", "downloads", "sensors", "website data", "storage", "pdf",
             "link handlers", "mailto", "protocol", "popups to tabs", "beforeunload", "leave page",
             "protected content", "drm", "widevine", "netflix", "spotify"] + SiteKind.all.map { $0.title.lowercased() }
        case .passwords:
            ["passwords", "saved passwords", "logins", "sign in", "username", "login", "never saved", "passkeys", "import",
             "export", "csv", "checkup", "weak", "reused", "leaked"]
        case .autofill:
            ["autofill", "addresses", "payment", "cards", "credit card", "phone", "email",
             "payment methods"]
        case .extensions:
            ["extensions", "add-ons", "web store", "keyboard shortcuts", "developer mode",
             "unpacked", "crx", "other sites", "off-store", "update", "updates"]
        case .system:
            ["hardware acceleration", "gpu", "proxy", "network", "background", "memory saver",
             "energy saver", "battery", "performance", "relaunch", "keep active", "reset",
             "restore defaults"]
        case .about: ["version", "chromium", "licenses", "update"]
        case .experiments: ["flags", "chrome flags", "about flags", "experimental", "features", "labs"]
        case .spaces:
            ["space", "spaces", "new space", "add space", "profile", "profiles", "add profile",
             "workspace", "share data", "shared data", "separate", "reorder", "color"]
        case .profile:
            ["space", "rename space", "delete space", "color", "edit space", "profile",
             "delete profile", "switch profile", "switch space", "import", "other browsers"]
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty || title.lowercased().contains(query)
            || keywords.contains { $0.contains(query) }
    }

    /// The pages for every space; the sidebar's Spaces follows them.
    static let browserWide: [Page] = [.general, .appearance, .search, .system]
    static let closing: [Page] = [.about]
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var searching: Bool

    var body: some View {
        let searchText = query.trimmingCharacters(in: .whitespaces)
        // Only a search needs the index: browsing pages skips building it.
        let entries = searchText.isEmpty ? [] : SettingsSearch.entries(store.state, experiments: store.experiments ?? [])
        let found = SettingsSearch.search(searchText, in: entries)
        // Nothing for what was typed: try it spelt the way settings spell it.
        let fixed = found.isEmpty ? SettingsSearch.corrected(searchText) : nil
        let refound = fixed.map { SettingsSearch.search($0, in: entries) } ?? []
        // A correction that finds nothing either isn't one.
        let correction = refound.isEmpty ? nil : fixed
        let results = correction == nil ? found : refound
        HStack(spacing: 0) {
            Sidebar(
                query: $query, results: results, searching: $searching,
                move: { step in
                    guard !results.isEmpty else { return }
                    selected = max(0, min(results.count - 1, selected + step))
                },
                submit: {
                    if results.indices.contains(selected) { open(results[selected].entry) }
                }
            )
            .frame(width: 216)
            Group {
                if searchText.isEmpty {
                    Detail()
                } else {
                    SearchResults(
                        query: correction ?? searchText, corrected: correction != nil,
                        results: results, selected: $selected, open: open)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        .background {
            // ⌘F goes to the search field, as in System Settings; on a
            // list page, to the list's own, as in Safari's History.
            Button("Search") {
                if query.isEmpty, [.history, .downloads, .bookmarks].contains(store.page) {
                    NotificationCenter.default.post(name: FilterField.focus, object: nil)
                } else {
                    searching = true
                }
            }
                .keyboardShortcut("f")
                .hidden()
        }
        .onChange(of: query) { _, text in
            selected = 0
            if !text.isEmpty && store.experiments == nil { store.loadExperiments() }
        }
        .onChange(of: store.place) { old, _ in store.went(from: old) }
        .onChange(of: store.find, initial: true) { _, find in
            guard let find else { return }
            query = find.text
            searching = true
            store.find = nil
        }
        .onChange(of: store.place, initial: true) { _, place in
            let name = store.shownSpace?.name ?? ""
            SettingsWindow.shared.retitle(place.page == .profile && !name.isEmpty ? name : place.page.title)
        }
    }

    private func open(_ entry: SettingEntry) {
        // A note is its own answer: it stays on show.
        guard !entry.isNote else { return }
        store.open(entry)
        query = ""
        searching = false
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @EnvironmentObject var store: Store
    @Binding var query: String
    let results: [SettingsSearch.Result]
    var searching: FocusState<Bool>.Binding
    let move: (Int) -> Void
    let submit: () -> Void

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: SettingsWindow.titlebar)
            SearchField(text: $query, focused: searching, move: move, submit: submit)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    let found = Set(results.map(\.entry.page))
                    pages(Page.browserWide.filter { !isSearching || found.contains($0) })
                    spaces(found: found)
                    let closing = Page.closing.filter { !isSearching || found.contains($0) }
                    if !closing.isEmpty {
                        SidebarHeader("Stead")
                        pages(closing)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
            if store.state.relaunchNeeded || store.state.flagsRelaunch {
                RelaunchCard()
                    .padding(10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
    }

    @ViewBuilder private func pages(_ shown: [Page]) -> some View {
        ForEach(shown) { item in
            SidebarRow(selected: !isSearching && item == store.page, action: { pick(item) }) {
                Tile(symbol: item.symbol, size: 20)
                Text(item.label)
            }
        }
    }

    /// Spaces, which also holds each space's own pages: it stays lit on
    /// them, and a search that finds something on them keeps it.
    @ViewBuilder private func spaces(found: Set<Page>) -> some View {
        if !isSearching || found.contains(where: { $0 == .spaces || $0.perProfile }) {
            SidebarRow(
                selected: !isSearching && (store.page == .spaces || store.page.perProfile),
                action: { pick(.spaces) }
            ) {
                Tile(symbol: Page.spaces.symbol, size: 20)
                Text(Page.spaces.label)
            }
        }
    }

    private func pick(_ item: Page) {
        // Pressed, then released: the second does nothing.
        if store.page != item { store.page = item }
        if store.site != nil { store.site = nil }
        if !query.isEmpty { query = "" }
    }
}

private struct SidebarHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.leading, 6)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }
}

/// Some changes wait for Stead to start again: this offers it.
private struct RelaunchCard: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Relaunch to apply")
                    .font(.system(size: 12, weight: .semibold))
                Text("Your tabs come back.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Relaunch") { store.command("relaunch") }
                .controlSize(.small)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06)))
    }
}

private struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let move: (Int) -> Void
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search Settings", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focused)
                .accessibilityLabel("Search Settings")
                .onSubmit(submit)
                .onKeyPress(.downArrow) {
                    move(1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    move(-1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    if text.isEmpty { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(focused.wrappedValue ? 0.25 : 0.06), lineWidth: 1))
    }
}

private struct SidebarRow<Label: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label()
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.11) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A sidebar selects on mouse-down, as Finder's and System Settings'
        // do; the button stays for the keyboard and accessibility.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    action()
                }
                .onEnded { _ in pressed = false })
    }
}

// MARK: - Detail

private struct Detail: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let kind = store.page == .sites ? store.site.flatMap(SiteKind.named) : nil
        let origin = store.page == .sites ? store.site.flatMap(OriginPage.origin) : nil
        let handlers = store.page == .sites && store.site == "handlers"
        let nested = kind != nil || origin != nil || handlers
        Group {
            switch store.page {
            case .general: GeneralPage()
            case .appearance: AppearancePage()
            case .search: SearchPage()
            case .privacy: PrivacyPage()
            case .history: HistoryPage()
            case .bookmarks: BookmarksPage()
            case .downloads: DownloadsPage()
            case .sites:
                if let kind {
                    SiteDetailPage(kind: kind)
                } else if let origin {
                    OriginPage(origin: origin).id(origin)
                } else if handlers {
                    HandlersPage()
                } else {
                    SitesPage()
                }
            case .passwords: PasswordsPage()
            case .autofill: AutofillPage()
            case .extensions: ExtensionsPage()
            case .system: SystemPage()
            case .about: AboutPage()
            case .experiments: ExperimentsPage()
            case .spaces: SpacesPage()
            case .profile: SpacePage()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.reveal, store.reveal)
        .background(RevealSeeker(reveal: store.reveal))
        .titleBar {
            HStack(spacing: 8) {
                let space = store.shownSpace
                if store.page.perProfile {
                    // Up to Spaces, and to the space these settings belong to.
                    Crumb(help: Page.spaces.title) {
                        store.page = .spaces
                        store.site = nil
                    } label: {
                        Tile(symbol: Page.spaces.symbol, size: 24)
                    }
                    Chevron()
                }
                if store.page == .profile {
                    SpaceDot(color: space?.color ?? "", size: 14)
                        .frame(width: 24, height: 24)
                    Text(space.map { $0.name.isEmpty ? "Space" : $0.name } ?? "Space")
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                } else {
                    if store.page.perProfile, let space {
                        Crumb(help: "\(space.name)’s settings") {
                            store.page = .profile
                            store.site = nil
                        } label: {
                            HStack(spacing: 6) {
                                SpaceDot(color: space.color, size: 10)
                                Text(space.name.isEmpty ? "Space" : space.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(height: 24)
                        }
                        Chevron()
                    }
                    if nested {
                        // Up to Websites, which holds this page.
                        Crumb(help: Page.sites.title) { store.site = nil } label: {
                            Tile(symbol: Page.sites.symbol, size: 24)
                        }
                        Chevron()
                        Tile(symbol: kind?.symbol ?? (handlers ? HandlersPage.symbol : "globe"), size: 24)
                        Text(kind?.title ?? origin.map(OriginPage.display) ?? HandlersPage.title)
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Tile(symbol: store.page.symbol, size: 24)
                        Text(store.page.title)
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.leading, 20)
            // Clear of Back and Forward, which the window's toolbar holds.
            .padding(.trailing, 96)
        }
    }
}

/// A step back up the header's path: its icon, which goes there.
private struct Crumb<Label: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            label()
                .opacity(hover ? 1 : 0.85)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}

private struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
}
