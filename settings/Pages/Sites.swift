// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// One permission sites can ask for, as Chromium names it in the snapshot.
struct SiteKind: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let detail: String
    /// Sites ask first, rather than just being allowed.
    var asks = true
    /// What sites get without asking: "Allowed" reads better than "Ask" here.
    var allowLabel = "Allowed"
    /// Has a default to choose here; some only keep sites of their own.
    var hasDefault = true

    static func named(_ id: String) -> SiteKind? {
        all.first { $0.id == id }
    }

    /// The choices for what sites do by default.
    var defaults: [(String, String)] {
        asks ? [("Sites can ask", "ask"), ("Don’t allow", "block")]
            : [(allowLabel, "allow"), ("Blocked", "block")]
    }

    static let groups: [(String, [SiteKind])] = [
        ("Permissions", [
            SiteKind(id: "location", title: "Location", symbol: "location.fill",
                     detail: "Maps, weather and delivery sites use where you are."),
            SiteKind(id: "camera", title: "Camera", symbol: "camera.fill",
                     detail: "For video calls and taking photos."),
            SiteKind(id: "microphone", title: "Microphone", symbol: "mic.fill",
                     detail: "For calls, voice search and recording."),
            SiteKind(id: "notifications", title: "Notifications", symbol: "bell.badge.fill",
                     detail: "Messages and alerts, even when the site isn’t open."),
            SiteKind(id: "clipboard", title: "Clipboard", symbol: "doc.on.clipboard.fill",
                     detail: "Reading what you’ve copied."),
            SiteKind(id: "window_management", title: "Window Management", symbol: "macwindow.on.rectangle",
                     detail: "Opening and placing windows across your displays."),
            SiteKind(id: "fonts", title: "Fonts", symbol: "textformat",
                     detail: "Using the fonts installed on your Mac, as design apps do."),
            SiteKind(id: "local_network", title: "Local Network", symbol: "network",
                     detail: "Reaching devices on your network, like printers and routers."),
            SiteKind(id: "idle", title: "Your Device Use", symbol: "moon.zzz.fill",
                     detail: "Knowing when you’re away, as chat apps do for your status."),
            SiteKind(id: "storage_access", title: "Embedded Content", symbol: "square.on.square.dashed",
                     detail: "Sites inside other sites using what they saved, like a comment box that remembers you."),
            SiteKind(id: "web_apps", title: "App Installation", symbol: "app.badge.fill",
                     detail: "Offering to install other sites as apps."),
        ]),
        ("Content", [
            SiteKind(id: "popups", title: "Pop-ups and Redirects", symbol: "rectangle.on.rectangle",
                     detail: "Windows and redirects that sites open on their own.", asks: false),
            SiteKind(id: "sound", title: "Sound", symbol: "speaker.wave.2.fill",
                     detail: "Playing audio.", asks: false),
            SiteKind(id: "javascript", title: "JavaScript", symbol: "curlybraces",
                     detail: "Most sites need it to work.", asks: false),
            SiteKind(id: "images", title: "Images", symbol: "photo.fill",
                     detail: "Showing pictures.", asks: false),
            SiteKind(id: "ads", title: "Intrusive Ads", symbol: "exclamationmark.octagon.fill",
                     detail: "Ads on sites known for abusive ones.", asks: false),
            SiteKind(id: "downloads", title: "Automatic Downloads", symbol: "arrow.down.circle.fill",
                     detail: "Downloading several files at once."),
            SiteKind(id: "auto_pip", title: "Picture in Picture", symbol: "pip.fill",
                     detail: "Floating video when you switch tabs.", asks: false),
            SiteKind(id: "insecure_content", title: "Insecure Content", symbol: "lock.open.fill",
                     detail: "Loading unencrypted parts of secure pages.", asks: false, hasDefault: false),
            SiteKind(id: "cookies", title: "Cookies", symbol: "circle.grid.2x2.fill",
                     detail: "Sites that always or never keep cookies, whatever your privacy settings.",
                     asks: false, hasDefault: false),
            SiteKind(id: "auto_fullscreen", title: "Automatic Full Screen", symbol: "arrow.up.left.and.arrow.down.right",
                     detail: "Going full screen without a click. Blocked unless you allow a site.",
                     asks: false, hasDefault: false),
        ]),
        ("Devices", [
            SiteKind(id: "usb", title: "USB Devices", symbol: "cable.connector",
                     detail: "Connecting to keyboards, boards and other USB devices."),
            SiteKind(id: "serial", title: "Serial Ports", symbol: "point.3.connected.trianglepath.dotted",
                     detail: "Talking to hardware over a serial port."),
            SiteKind(id: "hid", title: "Game Controllers and HID", symbol: "gamecontroller.fill",
                     detail: "Using controllers and other human interface devices."),
            SiteKind(id: "bluetooth", title: "Bluetooth", symbol: "dot.radiowaves.left.and.right",
                     detail: "Connecting to nearby Bluetooth devices."),
            SiteKind(id: "midi", title: "MIDI Devices", symbol: "pianokeys",
                     detail: "Controlling music instruments and gear."),
            SiteKind(id: "sensors", title: "Motion Sensors", symbol: "gyroscope",
                     detail: "Reading motion and light sensors.", asks: false),
            SiteKind(id: "vr", title: "Virtual Reality", symbol: "visionpro",
                     detail: "Using VR headsets."),
            SiteKind(id: "ar", title: "Augmented Reality", symbol: "arkit",
                     detail: "Tracking your camera’s position."),
            SiteKind(id: "hand_tracking", title: "Hand Tracking", symbol: "hand.raised.fill",
                     detail: "Following your hands, for VR and AR."),
            SiteKind(id: "web_printing", title: "Printers", symbol: "printer.fill",
                     detail: "Printing straight to your printers, without the print dialog."),
        ]),
        ("More", [
            SiteKind(id: "file_editing", title: "File Editing", symbol: "doc.badge.gearshape",
                     detail: "Changing files and folders you open with a site."),
            SiteKind(id: "background_sync", title: "Background Sync", symbol: "arrow.triangle.2.circlepath",
                     detail: "Finishing sends and uploads after you leave.", asks: false),
            SiteKind(id: "payment_handlers", title: "Payment Handlers", symbol: "creditcard.fill",
                     detail: "Installing payment apps.", asks: false),
            SiteKind(id: "sign_in", title: "Third-Party Sign-In", symbol: "person.badge.key.fill",
                     detail: "Prompts to sign in with another account.", asks: false),
            SiteKind(id: "keyboard_lock", title: "Keyboard Lock", symbol: "keyboard.fill",
                     detail: "Capturing every key, as games and remote desktops do."),
            SiteKind(id: "pointer_lock", title: "Pointer Lock", symbol: "cursorarrow.square",
                     detail: "Hiding and capturing the pointer, as games do."),
            SiteKind(id: "surface_control", title: "Shared Tab Control", symbol: "rectangle.on.rectangle.angled",
                     detail: "Scrolling and zooming a tab you’re sharing, as call apps do."),
            SiteKind(id: "v8_optimizer", title: "JavaScript Optimizer", symbol: "bolt.fill",
                     detail: "Faster JavaScript. Turning it off makes some attacks harder.", asks: false),
        ]),
    ]

    static let all: [SiteKind] = groups.flatMap(\.1)
}

struct SitesPage: View {
    @EnvironmentObject var store: Store
    @State private var showingData = false

    var body: some View {
        Form {
            Section {
                Button {
                    showingData = true
                } label: {
                    HStack(spacing: 10) {
                        Tile(symbol: "internaldrive.fill", size: 22)
                        Labelled(
                            title: "Website Data",
                            detail: "Cookies, storage and caches each site keeps on your Mac.")
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Picker(selection: Binding(
                    get: { store.state.pdfExternal },
                    set: { store.set("pdf_external", $0) }
                )) {
                    Text("Open in Stead").tag(false)
                    Text("Download").tag(true)
                } label: {
                    HStack(spacing: 10) {
                        Tile(symbol: "doc.richtext.fill", size: 22)
                        Text("PDFs").revealable("PDFs")
                    }
                }
                Button {
                    store.site = "handlers"
                } label: {
                    HStack(spacing: 10) {
                        Tile(symbol: HandlersPage.symbol, size: 22)
                        Labelled(
                            title: HandlersPage.title,
                            detail: "Sites that open email and other links, like mailto:.")
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Section {
                ToggleRow(
                    title: "Protected content",
                    detail: "Lets sites play copy-protected video and music, like Netflix and Spotify.",
                    path: \.protectedContent, key: "protected_content")
                if store.state.protectedContent {
                    WidevineRow()
                }
                ToggleRow(
                    title: "Remove permissions from unused sites",
                    detail: "Sites you haven’t visited in a while lose what you allowed them.",
                    path: \.revokeUnused, key: "revoke_unused")
                FlagRow(
                    title: "Open pop-ups as tabs",
                    detail: "Windows that sites open come up as tabs instead.",
                    flag: "popups-to-tabs")
                FlagRow(
                    title: "Let sites ask before you leave",
                    detail: "A site can check you meant to leave it, like with an unsaved form.",
                    flag: "disable-beforeunload", inverted: true)
            }
            ForEach(SiteKind.groups, id: \.0) { group in
                let kinds = group.1.filter { store.state.site($0.id) != nil }
                if !kinds.isEmpty {
                    Section(header: Header(group.0)) {
                        ForEach(kinds) { kind in
                            SiteKindRow(kind: kind)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingData) {
            SiteDataSheet(shown: $showingData)
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.site) { _, _ in presentAsked() }
    }

    /// chrome://settings/content/all opens the data list.
    private func presentAsked() {
        if store.site == "data" {
            store.site = nil
            showingData = true
        }
    }
}

/// What sites keep on this Mac, biggest first, with a way to remove it.
private struct SiteDataSheet: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    @State private var filter = ""

    private var entries: [Snapshot.SiteData] {
        filter.isEmpty ? store.state.siteData
            : store.state.siteData.filter { $0.site.localizedCaseInsensitiveContains(filter) }
    }

    private var total: Double { store.state.siteData.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Website Data")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                if store.state.siteDataState == "ready" {
                    Text("\(store.state.siteData.count) sites · \(bytes(total))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            FilterField(text: $filter, prompt: "Search sites")
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            Group {
                if store.state.siteDataState != "ready" {
                    VStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else if entries.isEmpty {
                    VStack {
                        Spacer()
                        Text(filter.isEmpty ? "No website data." : "No matching sites.")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    List(entries) { entry in
                        HStack(spacing: 10) {
                            Image(systemName: "globe")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.site).lineLimit(1)
                                Text(detail(entry))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                shown = false
                                store.site = "origin:https://\(entry.site)"
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                            }
                            .buttonStyle(.borderless)
                            .help("\(entry.site)’s permissions")
                            .accessibilityLabel("\(entry.site)’s permissions")
                            RemoveButton(help: "Remove \(entry.site)’s data") {
                                store.request("site_data_remove", entry.site)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: false))
                }
            }
            .frame(height: 300)
            HStack {
                Button("Remove All…") {
                    confirm(
                        "Remove all website data?",
                        "You’ll be signed out of sites, and they’ll forget what they stored here.",
                        button: "Remove All"
                    ) { store.request("site_data_remove_all") }
                }
                .disabled(store.state.siteData.isEmpty || store.state.siteDataState != "ready")
                Spacer()
                Button("Done") { shown = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { store.command("site_data_load") }
    }

    private func detail(_ entry: Snapshot.SiteData) -> String {
        let cookies = entry.cookies == 0 ? nil
            : "\(entry.cookies) cookie\(entry.cookies == 1 ? "" : "s")"
        return [entry.size > 0 ? bytes(entry.size) : nil, cookies]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func bytes(_ size: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

private struct SiteKindRow: View {
    @EnvironmentObject var store: Store
    let kind: SiteKind
    @State private var hover = false

    var body: some View {
        let site = store.state.site(kind.id)
        Button {
            store.site = kind.id
        } label: {
            HStack(spacing: 10) {
                Tile(symbol: kind.symbol, size: 22)
                Text(kind.title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let count = site?.exceptions.count, count > 0 {
                    Text("\(count) \(count == 1 ? "site" : "sites")")
                        .foregroundStyle(.tertiary)
                }
                Text(kind.hasDefault ? summary(site?.default) : "")
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func summary(_ value: String?) -> String {
        switch value {
        case "ask": "Ask"
        case "block": "Blocked"
        case "allow": kind.allowLabel
        default: ""
        }
    }
}

struct SiteDetailPage: View {
    @EnvironmentObject var store: Store
    let kind: SiteKind
    @State private var adding: String?

    var body: some View {
        let site = store.state.site(kind.id)
        let exceptions = site?.exceptions ?? []
        Form {
            Section {
                if let site, kind.hasDefault {
                    Picker(selection: Binding(
                        get: { site.default },
                        set: { store.request("site_default", ["type": kind.id, "value": $0]) }
                    )) {
                        ForEach(kind.defaults, id: \.1) { Text($0.0).tag($0.1) }
                    } label: {
                        Labelled(title: "By default", detail: kind.detail)
                    }
                    .disabled(site.managed)
                } else {
                    Labelled(title: kind.title, detail: kind.detail)
                }
            }
            let cookies = kind.id == "cookies"
            ExceptionList(
                kind: kind, title: "Allowed",
                rules: exceptions.filter { $0.value == "allow" || (!cookies && $0.value == "session") }
            ) { adding = "allow" }
            if cookies {
                ExceptionList(
                    kind: kind, title: "Cleared When You Quit",
                    rules: exceptions.filter { $0.value == "session" }
                ) { adding = "session" }
            }
            ExceptionList(
                kind: kind, title: "Not Allowed",
                rules: exceptions.filter { $0.value == "block" }
            ) { adding = "block" }
            if kind.asks, exceptions.contains(where: { $0.value == "ask" }) {
                ExceptionList(
                    kind: kind, title: "Ask",
                    rules: exceptions.filter { $0.value == "ask" }, add: nil)
            }
        }
        .sheet(item: Binding(
            get: { adding.map { AddSite.Choice(value: $0) } },
            set: { adding = $0?.value }
        )) { choice in
            AddSite(kind: kind, value: choice.value) { adding = nil }
        }
    }
}

private struct ExceptionList: View {
    @EnvironmentObject var store: Store
    let kind: SiteKind
    let title: String
    let rules: [Snapshot.Site.Exception]
    let add: (() -> Void)?

    var body: some View {
        Section {
            if rules.isEmpty {
                Text("No sites")
                    .foregroundStyle(.tertiary)
            }
            ForEach(rules, id: \.self) { rule in
                LabeledContent {
                    RemoveButton(help: "Use the default for this site") {
                        store.request("site_set", [
                            "type": kind.id, "pattern": rule.pattern,
                            "secondary": rule.secondary, "value": "default",
                        ])
                    }
                } label: {
                    Text(SiteName.display(rule.pattern))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(rule.pattern)
                }
            }
            if let add {
                HStack {
                    Button("Add Site…", action: add)
                    Spacer()
                }
            }
        } header: {
            Header(title)
        }
    }
}

enum SiteName {
    /// "https://[*.]example.com:443" reads as "example.com".
    static func display(_ pattern: String) -> String {
        var text = pattern
        for prefix in ["https://", "http://", "[*.]"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.hasPrefix("[*.]") { text.removeFirst(4) }
        if text.hasSuffix(":443") { text.removeLast(4) }
        return text
    }
}

private struct AddSite: View {
    struct Choice: Identifiable {
        let value: String
        var id: String { value }
    }

    @EnvironmentObject var store: Store
    let kind: SiteKind
    let value: String
    let close: () -> Void
    @State private var site = ""
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: value == "allow" ? "Allow a Site" : value == "session" ? "Clear a Site’s Cookies" : "Block a Site",
            message: value == "session"
                ? "This site’s cookies are deleted each time you quit Stead."
                : "\(kind.title) stays \(value == "allow" ? "allowed" : "blocked") for this site, whatever the default.",
            confirm: "Add", error: error,
            canConfirm: !site.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: close,
            done: {
                var pattern = site.trimmingCharacters(in: .whitespaces)
                // A bare domain covers its subdomains, as people mean it.
                if !pattern.contains("://") && !pattern.hasPrefix("[*.]") {
                    pattern = "[*.]" + pattern
                }
                let reply = store.request("site_set", [
                    "type": kind.id, "pattern": pattern, "value": value,
                ])
                if reply.ok { close() } else { error = reply.error }
            }
        ) {
            SheetField(label: "Site", prompt: "example.com", text: $site)
        }
    }
}

/// One website's own choice for each permission, and the data it keeps.
/// chrome://settings/content/siteDetails, as page info links to it.
struct OriginPage: View {
    /// "origin:https://example.com" names one.
    static func origin(_ target: String) -> String? {
        target.hasPrefix("origin:") ? String(target.dropFirst(7)) : nil
    }

    static func display(_ origin: String) -> String {
        URL(string: origin)?.host() ?? origin
    }

    @EnvironmentObject var store: Store
    let origin: String
    @State private var values: [String: String] = [:]
    @State private var domain = ""
    @State private var failed: String?

    private var usage: Snapshot.SiteData? {
        store.state.siteData.first { $0.site == domain }
    }

    var body: some View {
        Form {
            if let failed {
                Text(failed).foregroundStyle(.secondary)
            } else {
                Section {
                    LabeledContent {
                        Button("Remove…") {
                            confirm(
                                "Remove \(domain)’s data?",
                                "You’ll be signed out of \(domain), and it forgets what it stored here.",
                                button: "Remove"
                            ) { store.request("site_data_remove", domain) }
                        }
                        .disabled(usage == nil)
                    } label: {
                        Labelled(title: "Website Data", detail: dataDetail)
                    }
                    LabeledContent {
                        Button("Reset…") {
                            confirm(
                                "Reset \(Self.display(origin))’s permissions?",
                                "It goes back to your defaults for everything.",
                                button: "Reset"
                            ) { reset() }
                        }
                        .disabled(!values.values.contains { $0 != "default" })
                    } label: {
                        Labelled(title: "Permissions", detail: "What this site may do, where it differs from your defaults.")
                    }
                }
                ForEach(SiteKind.groups, id: \.0) { group in
                    let kinds = group.1.filter { values[$0.id] != nil }
                    if !kinds.isEmpty {
                        Section(header: Header(group.0)) {
                            ForEach(kinds) { kind in row(kind) }
                        }
                    }
                }
            }
        }
        .onAppear {
            load()
            store.command("site_data_load")
        }
        .onChange(of: store.state.sites.map(\.exceptions)) { _, _ in load() }
        .onChange(of: store.state.sites.map(\.default)) { _, _ in load() }
    }

    private var dataDetail: String {
        switch store.state.siteDataState {
        case "ready":
            guard let usage else { return "\(domain) keeps nothing on your Mac." }
            let size = ByteCountFormatter.string(fromByteCount: Int64(usage.size), countStyle: .file)
            return "\(size) across \(domain)."
        default:
            return "Measuring…"
        }
    }

    private func row(_ kind: SiteKind) -> some View {
        Picker(selection: Binding(
            get: { values[kind.id] ?? "default" },
            set: { value in
                store.request("site_origin_set", ["origin": origin, "type": kind.id, "value": value])
                load()
            }
        )) {
            Text(defaultLabel(kind)).tag("default")
            Divider()
            ForEach(choices(kind), id: \.1) { Text($0.0).tag($0.1) }
        } label: {
            HStack(spacing: 10) {
                Tile(symbol: kind.symbol, size: 22)
                Text(kind.title)
            }
        }
        .accessibilityLabel(kind.title)
    }

    private func choices(_ kind: SiteKind) -> [(String, String)] {
        if kind.id == "cookies" {
            return [("Allow", "allow"), ("Clear when you quit", "session"), ("Block", "block")]
        }
        return kind.asks
            ? [("Ask", "ask"), ("Allow", "allow"), ("Block", "block")]
            : [("Allow", "allow"), ("Block", "block")]
    }

    private func defaultLabel(_ kind: SiteKind) -> String {
        let name: String? = switch store.state.site(kind.id)?.default {
        case "ask": "Ask"
        case "allow": "Allow"
        case "block": "Block"
        case "session": "Clear when you quit"
        default: nil
        }
        return name.map { "Default (\($0))" } ?? "Default"
    }

    private func load() {
        let reply = store.request("site_origin", origin)
        guard reply.ok else {
            failed = reply.error ?? "That isn’t a website."
            return
        }
        failed = nil
        domain = reply.values["domain"] as? String ?? ""
        var next: [String: String] = [:]
        for case let item as [String: Any] in reply.values["permissions"] as? [Any] ?? [] {
            if let id = item["id"] as? String, let value = item["value"] as? String {
                next[id] = value
            }
        }
        values = next
    }

    private func reset() {
        for (id, value) in values where value != "default" {
            store.request("site_origin_set", ["origin": origin, "type": id, "value": "default"])
        }
        load()
    }
}

/// Sites that open links like mailto: and web+ ones, and which is default.
struct HandlersPage: View {
    static let title = "Link Handlers"
    static let symbol = "link"

    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                ToggleRow(
                    title: "Sites can ask to open links",
                    detail: "Like a mail site offering to open email links.",
                    path: \.handlersEnabled, key: "handlers_enabled")
            }
            if store.state.handlers.isEmpty {
                Section {
                    Text("No sites open links yet.")
                        .foregroundStyle(.tertiary)
                }
            }
            ForEach(store.state.handlers, id: \.protocol) { group in
                Section(header: Header(group.protocol + ":")) {
                    ForEach(group.handlers, id: \.self) { handler in
                        LabeledContent {
                            HStack(spacing: 10) {
                                if handler.default {
                                    Text("Default").foregroundStyle(.secondary)
                                } else {
                                    Button("Make Default") {
                                        store.request("handler_default", fields(handler))
                                    }
                                }
                                RemoveButton(help: "Stop \(handler.host) opening \(group.protocol): links") {
                                    store.request("handler_remove", fields(handler))
                                }
                            }
                        } label: {
                            Text(handler.host)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(handler.url)
                        }
                    }
                }
            }
            if !store.state.handlersIgnored.isEmpty {
                Section {
                    ForEach(store.state.handlersIgnored, id: \.self) { handler in
                        LabeledContent {
                            RemoveButton(help: "Let \(handler.host) ask again") {
                                store.request("handler_unignore", fields(handler))
                            }
                        } label: {
                            Text("\(handler.host) · \(handler.protocol):")
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                } header: {
                    Header("Not Allowed")
                } footer: {
                    Footer("These sites asked and you said no; they won’t ask again.")
                }
            }
        }
    }

    private func fields(_ handler: Snapshot.Handler) -> [String: Any] {
        ["protocol": handler.protocol, "url": handler.url]
    }
}

/// Google’s Widevine module, which protected content needs. Stead downloads it
/// from Google only once asked, then keeps just that module up to date.
struct WidevineRow: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let version = store.state.widevineVersion
        let installing = store.state.widevineInstalling
        if version.isEmpty {
            LabeledContent {
                Button(installing ? "Downloading…" : "Download") {
                    store.widevineFailed = false
                    store.command("widevine_install")
                }
                .disabled(installing)
            } label: {
                Labelled(
                    title: "Widevine",
                    detail: store.widevineFailed && !installing
                        ? "Couldn’t download it. Check your connection and try again."
                        : "Protected content needs Google’s Widevine module. Stead downloads it from Google, then checks Google only for its updates.")
            }
        } else {
            LabeledContent {
                Text(version)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } label: {
                Labelled(
                    title: "Widevine",
                    detail: "Installed. Stead checks Google only for this module’s updates.")
            }
        }
    }
}
