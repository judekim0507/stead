// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case general, search, websites, privacy, passwords, extensions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .search: "Search"
        case .websites: "Websites"
        case .privacy: "Privacy & Security"
        case .passwords: "Passwords & Autofill"
        case .extensions: "Extensions"
        case .about: "About Stead"
        }
    }

    /// The sidebar's shorter name.
    var label: String {
        switch self {
        case .privacy: "Privacy"
        case .passwords: "Passwords"
        case .about: "About"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .search: "magnifyingglass"
        case .websites: "globe"
        case .privacy: "hand.raised.fill"
        case .passwords: "key.fill"
        case .extensions: "puzzlepiece.extension.fill"
        case .about: "info"
        }
    }

    /// What a search in the sidebar finds the page by, besides its name.
    var keywords: [String] {
        switch self {
        case .general: ["default browser", "startup", "launch", "restore", "downloads", "folder"]
        case .search: ["search engine", "google", "suggestions", "site search", "keyword", "tab"]
        case .websites: ["zoom", "font", "text size", "pop-ups", "popups", "notifications", "permissions", "site settings"]
        case .privacy: ["cookies", "tracking", "https", "secure", "do not track", "clear", "history", "cache", "browsing data"]
        case .passwords: ["passwords", "autofill", "addresses", "payment", "cards", "sign in"]
        case .extensions: ["extensions", "add-ons", "web store", "ublock"]
        case .about: ["version", "chromium", "licenses", "update"]
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty || title.lowercased().contains(query)
            || keywords.contains { $0.contains(query) }
    }

    static let groups: [(String?, [Page])] = [
        (nil, [.general, .search, .websites]),
        ("Privacy & Security", [.privacy, .passwords]),
        ("Stead", [.extensions, .about]),
    ]
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var page: Page = .general
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(page: $page, query: $query)
                .frame(width: 216)
            Detail(page: page)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        .onChange(of: page, initial: true) { _, page in
            SettingsWindow.shared.retitle(page.title)
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @EnvironmentObject var store: Store
    @Binding var page: Page
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: SettingsWindow.titlebar)
            SearchField(text: $query)
                .padding(.horizontal, 10)
            ProfileCard(name: store.state.profile.name) {
                store.open("chrome://settings/manageProfile")
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Page.groups.indices, id: \.self) { index in
                        let (header, pages) = Page.groups[index]
                        let shown = pages.filter { $0.matches(query) }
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
                                SidebarRow(page: item, selected: item == page) {
                                    page = item
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
            .onChange(of: query) { _, query in
                // Searching shows the first page that matches.
                if !page.matches(query), let first = Page.allCases.first(where: { $0.matches(query) }) {
                    page = first
                }
            }
        }
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
    }
}

private struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(focused ? 0.25 : 0.06), lineWidth: 1))
    }
}

private struct ProfileCard: View {
    let name: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(
                        LinearGradient(
                            colors: [Color(white: 0.52), Color(white: 0.32)],
                            startPoint: .top, endPoint: .bottom))
                    Text(String(name.first ?? "S").uppercased())
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 28, height: 28)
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

private struct SidebarRow: View {
    let page: Page
    let selected: Bool
    let action: () -> Void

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
    }
}

/// A section's icon: a small glass slab with its glyph.
struct Tile: View {
    let symbol: String
    var size: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [Color(white: 0.43), Color(white: 0.25)],
                    startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.32), .white.opacity(0.04)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 0.75)
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 0.5, y: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// MARK: - Detail

private struct Detail: View {
    @EnvironmentObject var store: Store
    let page: Page

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Tile(symbol: page.symbol, size: 24)
                Text(page.title)
                    .font(.system(size: 15, weight: .bold))
                Spacer()
            }
            .padding(.leading, 22)
            .frame(height: SettingsWindow.titlebar)
            Group {
                switch page {
                case .general: GeneralPage()
                case .search: SearchPage()
                case .websites: WebsitesPage()
                case .privacy: PrivacyPage()
                case .passwords: PasswordsPage()
                case .extensions: ExtensionsPage()
                case .about: AboutPage()
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 0, for: .scrollContent)
        }
    }
}

/// A row's label with a line of explanation under it.
private struct Labelled: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct GeneralPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section(header: Header("Default Browser")) {
                if store.state.defaultBrowser == "yes" {
                    LabeledContent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } label: {
                        Labelled(title: "Stead is your default browser")
                    }
                } else {
                    LabeledContent {
                        Button("Make Default") { store.command("make_default") }
                    } label: {
                        Labelled(
                            title: "Stead isn’t your default browser",
                            detail: "Links you open in other apps go to your default browser.")
                    }
                }
            }
            Section(header: Header("On Launch")) {
                Picker(selection: store.binding(\.startup, "startup")) {
                    Text("Windows from last time").tag("restore")
                    Text("A new tab").tag("new_tab")
                } label: {
                    Labelled(title: "Open with")
                }
            }
            Section(header: Header("Downloads")) {
                LabeledContent {
                    HStack(spacing: 8) {
                        FolderLabel(path: store.state.downloadDir)
                        Button("Change…") { chooseFolder() }
                    }
                } label: {
                    Labelled(title: "Save files to")
                }
                Toggle(isOn: store.binding(\.askDownload, "ask_download")) {
                    Labelled(title: "Ask where to save each file")
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: store.state.downloadDir)
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url {
                store.set("download_dir", url.path)
            }
        }
        if let window = SettingsWindow.shared.current {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(panel.runModal())
        }
    }
}

private struct FolderLabel: View {
    let path: String

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 16, height: 16)
            Text(FileManager.default.displayName(atPath: path))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(path)
    }
}

private struct SearchPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                Picker(selection: store.binding(\.engine, "engine")) {
                    ForEach(store.state.engines) { engine in
                        Text(engine.name).tag(engine.id)
                    }
                } label: {
                    Labelled(
                        title: "Search engine",
                        detail: "What the command bar searches when you type something that isn’t an address.")
                }
                Toggle(isOn: store.binding(\.suggest, "suggest")) {
                    Labelled(
                        title: "Suggest as you type",
                        detail: "Your search engine sees what you type in the command bar.")
                }
            }
            Section {
                if store.state.siteSearch.isEmpty {
                    Text("Sites you search appear here.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.state.siteSearch) { site in
                        LabeledContent {
                            HStack(spacing: 6) {
                                Text(site.keyword)
                                    .foregroundStyle(.secondary)
                                KeyCap(text: "tab")
                            }
                        } label: {
                            Text(site.name)
                        }
                    }
                }
            } header: {
                Header("Site Search")
            } footer: {
                Text("Type a site’s name in the command bar, then press Tab to search it directly.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent {
                    Button("Manage…") { store.open("chrome://settings/searchEngines") }
                } label: {
                    Labelled(title: "All search engines and shortcuts")
                }
            }
        }
    }
}

private struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
    }
}

private struct WebsitesPage: View {
    @EnvironmentObject var store: Store

    private static let zooms = [50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200]
    private static let fonts: [(String, Int)] = [
        ("Very Small", 9), ("Small", 12), ("Medium", 16), ("Large", 20), ("Very Large", 24),
    ]

    var body: some View {
        Form {
            Section(header: Header("Appearance")) {
                Picker(selection: store.binding(\.zoom, "zoom")) {
                    ForEach(Self.zooms, id: \.self) { Text("\($0)%").tag($0) }
                    if !Self.zooms.contains(store.state.zoom) {
                        Text("\(store.state.zoom)%").tag(store.state.zoom)
                    }
                } label: {
                    Labelled(title: "Page zoom", detail: "Sites you’ve zoomed keep their own zoom.")
                }
                Picker(selection: store.binding(\.fontSize, "font_size")) {
                    ForEach(Self.fonts, id: \.1) { Text($0.0).tag($0.1) }
                    if !Self.fonts.contains(where: { $0.1 == store.state.fontSize }) {
                        Text("\(store.state.fontSize) pt").tag(store.state.fontSize)
                    }
                } label: {
                    Labelled(title: "Text size")
                }
            }
            Section(header: Header("Permissions")) {
                Toggle(isOn: store.binding(\.blockPopups, "block_popups")) {
                    Labelled(title: "Block pop-ups and redirects")
                }
                Toggle(isOn: store.binding(\.notifications, "notifications")) {
                    Labelled(
                        title: "Let sites ask to send notifications",
                        detail: "Sites you’ve already allowed or blocked keep your choice.")
                }
                LabeledContent {
                    Button("Open…") { store.open("chrome://settings/content") }
                } label: {
                    Labelled(title: "Site settings", detail: "Camera, location, cookies and more, site by site.")
                }
            }
        }
    }
}

private struct PrivacyPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section(header: Header("Tracking")) {
                Toggle(isOn: store.binding(\.blockThirdPartyCookies, "block_third_party_cookies")) {
                    Labelled(
                        title: "Block third-party cookies",
                        detail: "Sites can’t follow you across other sites with cookies.")
                }
                Toggle(isOn: store.binding(\.dnt, "dnt")) {
                    Labelled(title: "Ask sites not to track you")
                }
            }
            Section(header: Header("Security")) {
                Toggle(isOn: store.binding(\.httpsFirst, "https_first")) {
                    Labelled(
                        title: "Always use secure connections",
                        detail: "Stead warns you before it loads a site over plain HTTP.")
                }
            }
            Section(header: Header("Browsing Data")) {
                LabeledContent {
                    Button("Clear…") { store.open("chrome://settings/clearBrowserData") }
                } label: {
                    Labelled(title: "Clear browsing data", detail: "History, cookies, cached files and more.")
                }
                LabeledContent {
                    Button("Show…") { store.open("chrome://history") }
                } label: {
                    Labelled(title: "History")
                }
            }
        }
    }
}

private struct PasswordsPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section(header: Header("Passwords")) {
                Toggle(isOn: store.binding(\.savePasswords, "save_passwords")) {
                    Labelled(title: "Offer to save passwords")
                }
                Toggle(isOn: store.binding(\.autosignin, "autosignin")) {
                    Labelled(
                        title: "Sign in automatically",
                        detail: "Use saved passwords to sign in to sites without asking.")
                }
                LabeledContent {
                    Button("Open…") { store.open("chrome://password-manager/passwords") }
                } label: {
                    Labelled(title: "Saved passwords")
                }
            }
            Section(header: Header("Autofill")) {
                Toggle(isOn: store.binding(\.autofillAddresses, "autofill_addresses")) {
                    Labelled(title: "Addresses and more")
                }
                Toggle(isOn: store.binding(\.autofillCards, "autofill_cards")) {
                    Labelled(title: "Payment methods")
                }
                LabeledContent {
                    Button("Manage…") { store.open("chrome://settings/autofill") }
                } label: {
                    Labelled(title: "Saved addresses and cards")
                }
            }
        }
    }
}

private struct ExtensionsPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                if store.state.extensions.isEmpty {
                    Text("No extensions yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.state.extensions) { item in
                    ExtensionRow(item: item)
                }
            } header: {
                Header("Installed")
            }
            Section {
                LabeledContent {
                    Button("Open Web Store…") { store.open("https://chromewebstore.google.com/category/extensions") }
                } label: {
                    Labelled(title: "Get extensions", detail: "Add to Stead from the Chrome Web Store.")
                }
                LabeledContent {
                    Button("Manage…") { store.open("chrome://extensions") }
                } label: {
                    Labelled(title: "Permissions, shortcuts and developer mode")
                }
            }
        }
    }
}

private struct ExtensionRow: View {
    @EnvironmentObject var store: Store
    let item: Snapshot.Extension

    var body: some View {
        HStack(spacing: 10) {
            ExtensionIcon(path: item.icon)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    Text(item.version)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                if !item.description.isEmpty {
                    Text(item.description)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .opacity(item.enabled ? 1 : 0.55)
            Spacer(minLength: 8)
            Menu {
                Button("Details") { store.open("chrome://extensions/?id=\(item.id)") }
                if item.removable {
                    Divider()
                    Button("Remove…") { confirmRemove() }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            Toggle(
                "",
                isOn: Binding(
                    get: { item.enabled },
                    set: { store.command("extension_enabled", ["id": item.id, "enabled": $0]) })
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!item.removable)
        }
        .padding(.vertical, 2)
    }

    private func confirmRemove() {
        let alert = NSAlert()
        alert.messageText = "Remove “\(item.name)”?"
        alert.informativeText = "Its data and settings are removed from Stead too."
        alert.icon = NSImage(contentsOfFile: item.icon) ?? NSApp.applicationIconImage
        let remove = alert.addButton(withTitle: "Remove")
        remove.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        let id = item.id
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                Store.shared.command("remove_extension", id)
            }
        }
        if let window = SettingsWindow.shared.current {
            alert.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(alert.runModal())
        }
    }
}

private struct ExtensionIcon: View {
    let path: String

    var body: some View {
        Group {
            if let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Tile(symbol: "puzzlepiece.extension.fill", size: 28)
            }
        }
        .frame(width: 28, height: 28)
    }
}

private struct AboutPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                    Text("Stead")
                        .font(.system(size: 20, weight: .bold))
                    Text("Version \(store.state.version)")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Built on ungoogled-chromium, with its interface in Rust.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            Section {
                LabeledContent {
                    Button("Open…") { store.open("chrome://settings") }
                } label: {
                    Labelled(title: "Chromium settings", detail: "Everything Chromium offers, including what isn’t here.")
                }
                LabeledContent {
                    Button("View…") { store.open("chrome://credits") }
                } label: {
                    Labelled(title: "Open-source licenses")
                }
            }
        }
    }
}

/// A section's title: quieter than the rows it heads.
private struct Header: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}
