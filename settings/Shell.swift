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
        }
    }

    /// What a search in the sidebar finds the page by, besides its name.
    var keywords: [String] {
        switch self {
        case .general:
            ["default browser", "startup", "launch", "restore", "pages", "downloads", "folder",
             "quit", "open files", "import", "bookmarks", "other browsers", "chrome", "arc",
             "languages", "spell check", "spelling", "profile", "profiles", "picture", "avatar",
             "add profile", "delete profile", "switch profile"]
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
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty || title.lowercased().contains(query)
            || keywords.contains { $0.contains(query) }
    }

    static let groups: [(String?, [Page])] = [
        (nil, [.general, .appearance, .search]),
        ("Privacy & Security", [.privacy, .sites, .passwords, .autofill]),
        ("Library", [.history, .bookmarks, .downloads]),
        ("Stead", [.extensions, .system, .about]),
    ]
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
            // ⌘F goes to the search field, as in System Settings.
            Button("Search") { searching = true }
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
        .onChange(of: store.page, initial: true) { _, page in
            SettingsWindow.shared.retitle(page.title)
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
    @State private var renaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: SettingsWindow.titlebar)
            SearchField(text: $query, focused: searching, move: move, submit: submit)
                .padding(.horizontal, 10)
            ProfileCard(name: store.state.profile.name, png: store.state.profile.avatarPng) { renaming = true }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .sheet(isPresented: $renaming) { RenameProfile(shown: $renaming) }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Page.groups.indices, id: \.self) { index in
                        let (header, pages) = Page.groups[index]
                        let found = Set(results.map(\.entry.page))
                        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
                        let shown = pages.filter { !searching || found.contains($0) }
                        if !shown.isEmpty {
                            if let header {
                                Text(header)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .padding(.leading, 6)
                                    .padding(.top, 14)
                                    .padding(.bottom, 4)
                            }
                            ForEach(shown) { item in
                                SidebarRow(page: item, selected: !searching && item == store.page) {
                                    // Pressed, then released: the second does nothing.
                                    if store.page != item { store.page = item }
                                    if store.site != nil { store.site = nil }
                                    if !query.isEmpty { query = "" }
                                }
                            }
                        }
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

/// The profile's picture, or its initial on grey.
struct ProfileAvatar: View {
    let name: String
    let png: String
    var size: CGFloat = 28

    var body: some View {
        if let data = Data(base64Encoded: png), let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .clipShape(Circle())
                .frame(width: size, height: size)
        } else {
            ZStack {
                Circle().fill(
                    LinearGradient(
                        colors: [Color(white: 0.52), Color(white: 0.32)],
                        startPoint: .top, endPoint: .bottom))
                Text(String(name.first ?? "S").uppercased())
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }
}

private struct ProfileCard: View {
    let name: String
    var png = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ProfileAvatar(name: name, png: png)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name.isEmpty ? "Profile" : name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("Stead profile")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(hover ? 0.1 : 0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Editing this profile's name and picture, or, `adding`, making a new one.
struct RenameProfile: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    var adding = false
    @State private var name = ""
    @State private var avatar = -1
    @State private var avatars: [(index: Int, label: String, png: String)] = []
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: adding ? "Add a Profile" : "Edit Profile",
            message: adding
                ? "A profile keeps its own history, passwords, extensions and sign-ins. It opens in a new window."
                : "Stead shows these in the menu bar and the Profiles menu.",
            confirm: adding ? "Add" : "Save", error: error,
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: { shown = false },
            done: save
        ) {
            SheetField(label: "Name", text: $name)
            VStack(alignment: .leading, spacing: 6) {
                Text("Picture")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 8), count: 7), spacing: 8) {
                        choice(-1, label: "Initials") {
                            ProfileAvatar(name: name, png: "", size: 40)
                        }
                        ForEach(avatars, id: \.index) { item in
                            choice(item.index, label: item.label) {
                                ProfileAvatar(name: name, png: item.png, size: 40)
                            }
                        }
                    }
                    .padding(4)
                }
                .frame(height: 160)
            }
        }
        .onAppear {
            if !adding {
                name = store.state.profile.name
                avatar = store.state.profile.avatar
            }
            let list = store.request("profile_avatars").values["avatars"] as? [[String: Any]] ?? []
            avatars = list.compactMap { item in
                guard let index = item["index"] as? Int, let png = item["png"] as? String else { return nil }
                return (index, item["label"] as? String ?? "", png)
            }
        }
    }

    private func choice<Content: View>(
        _ index: Int, label: String, @ViewBuilder content: () -> Content
    ) -> some View {
        Button {
            avatar = index
        } label: {
            content()
                .padding(2)
                .overlay(
                    Circle().strokeBorder(
                        avatar == index ? Color.accentColor : .clear, lineWidth: 2.5))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(avatar == index ? .isSelected : [])
    }

    private func save() {
        if adding {
            let reply = store.request("profile_add", ["name": name, "avatar": avatar])
            if reply.ok { shown = false } else { error = reply.error }
            return
        }
        if name != store.state.profile.name {
            let reply = store.request("profile_rename", name)
            guard reply.ok else {
                error = reply.error
                return
            }
        }
        if avatar != store.state.profile.avatar {
            let reply = store.request("profile_avatar", avatar)
            guard reply.ok else {
                error = reply.error
                return
            }
        }
        shown = false
    }
}

private struct SidebarRow: View {
    let page: Page
    let selected: Bool
    let action: () -> Void
    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Tile(symbol: page.symbol, size: 20)
                Text(page.label)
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

/// Back and Forward through the pages shown, as in System Settings.
private struct HistoryButtons: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let arrows = HStack(spacing: 0) {
            arrow("chevron.left", "Back", enabled: !store.back.isEmpty, key: "[") { store.goBack() }
            arrow("chevron.right", "Forward", enabled: !store.forward.isEmpty, key: "]") { store.goForward() }
        }
        .padding(.horizontal, 3)
        // One pill of glass, as a toolbar's back and forward.
        if #available(macOS 26.0, *) {
            arrows.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            arrows
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        }
    }

    private func arrow(
        _ symbol: String, _ label: String, enabled: Bool, key: KeyEquivalent, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .disabled(!enabled)
        .keyboardShortcut(key, modifiers: .command)
        .help(label)
        .accessibilityLabel(label)
    }
}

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
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.reveal, store.reveal)
        .background(RevealSeeker(reveal: store.reveal))
        .titleBar {
            HStack(spacing: 9) {
                if nested {
                    // Up to Websites, which holds this page.
                    Button(Page.sites.title) { store.site = nil }
                        .buttonStyle(.plain)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Tile(symbol: kind?.symbol ?? (handlers ? HandlersPage.symbol : "globe"), size: 24)
                    Text(kind?.title ?? origin.map(OriginPage.display) ?? HandlersPage.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Tile(symbol: store.page.symbol, size: 24)
                    Text(store.page.title)
                        .font(.system(size: 15, weight: .bold))
                }
                Spacer()
                HistoryButtons()
            }
            .padding(.leading, 20)
            .padding(.trailing, 14)
        }
    }
}
