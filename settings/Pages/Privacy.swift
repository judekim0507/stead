// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct PrivacyPage: View {
    @EnvironmentObject var store: Store
    @State private var clearing = false
    @State private var keys = false

    var body: some View {
        Form {
            Section(header: Header("Tracking")) {
                Picker(selection: store.binding(\.cookies, "cookies")) {
                    Text("Allow all").tag(0)
                    Text("Block in private windows").tag(2)
                    Text("Block").tag(1)
                } label: {
                    Labelled(
                        title: "Third-party cookies",
                        detail: "Blocking them stops sites following you across other sites.")
                }
                ToggleRow(title: "Ask sites not to track you", path: \.dnt, key: "dnt")
                Picker(selection: referrers) {
                    Text("Always").tag(0)
                    Text("Only to the same site").tag(1)
                    Text("Only its address, to the same site").tag(2)
                    Text("Never").tag(3)
                } label: {
                    Labelled(
                        title: "Tell sites the page you came from",
                        detail: "A link’s site learns the page that led you there.")
                }
                ToggleRow(
                    title: "Clear cookies when you quit",
                    detail: "Sites forget you each time Stead closes, so you sign in again.",
                    path: \.clearOnExit, key: "clear_on_exit")
                ToggleRow(
                    title: "Preload pages",
                    detail: "Faster loading, but sites you might visit learn of it before you do.",
                    path: \.preload, key: "preload")
            }
            Section(header: Header("Fingerprinting")) {
                FlagRow(
                    title: "Vary canvas images",
                    detail: "Sites that read what a page draws get slightly changed pixels each visit, so they can’t recognize you by them.",
                    flag: "fingerprinting-canvas-image-data-noise")
                FlagRow(
                    title: "Vary text measurements",
                    detail: "Text measures slightly differently each visit.",
                    flag: "fingerprinting-canvas-measuretext-noise")
                FlagRow(
                    title: "Vary element sizes",
                    detail: "Page elements measure slightly differently each visit.",
                    flag: "fingerprinting-client-rects-noise")
                FlagRow(
                    title: "Hide your graphics card",
                    detail: "Sites see a generic one instead of your Mac’s.",
                    flag: "spoof-webgl-info")
                FlagRow(
                    title: "Share less about your Mac",
                    detail: "Sites get fewer system details and see two processor cores.",
                    flag: "reduced-system-info")
                FlagRow(
                    title: "Send client hints",
                    detail: "Details about Stead and your Mac that sites can ask for.",
                    flag: "remove-client-hints", inverted: true)
            }
            Section(header: Header("Security")) {
                ToggleRow(
                    title: "Always use secure connections",
                    detail: "Stead warns you before it loads a site over plain HTTP.",
                    path: \.httpsFirst, key: "https_first")
                SecureDns()
                ActionRow(
                    title: "Certificates",
                    detail: "Stead trusts the certificates in your Mac’s keychain.",
                    button: "Open Keychain Access…"
                ) { openSystem("com.apple.keychainaccess") }
                FlagRow(
                    title: "Require public certificate logs",
                    detail: "Stead refuses certificates that weren’t logged publicly, as most browsers do.",
                    flag: "enforce-certificate-transparency")
                FlagRow(
                    title: "Spell out international addresses",
                    detail: "Shows addresses like xn--pple-43d.com as they are, so a lookalike can’t pass for a real site.",
                    flag: "force-punycode-hostnames")
                ActionRow(
                    title: "Security keys",
                    detail: "USB keys you sign in with: their PIN, sign-ins and fingerprints.",
                    button: "Manage…"
                ) { keys = true }
            }
            Section(header: Header("Browsing Data")) {
                ActionRow(
                    title: "Clear browsing data",
                    detail: "History, cookies, cached files and more.",
                    button: "Clear…"
                ) { clearing = true }
                FlagRow(
                    title: "Clear all browsing data when you quit",
                    detail: "History, cookies, cached files and more go each time Stead closes.",
                    flag: "clear-data-on-exit")
                FlagRow(
                    title: "Keep history older than three months",
                    flag: "keep-old-history")
                ActionRow(title: "History", detail: "The pages you’ve visited.", button: "Show") {
                    store.page = .history
                }
            }
        }
        .sheet(isPresented: $clearing) {
            ClearData(shown: $clearing)
        }
        .sheet(isPresented: $keys) {
            SecurityKeySheet { keys = false }
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
    }

    /// Referrers, strictest flag first: none, minimal, cross-origin removed.
    private var referrers: Binding<Int> {
        Binding(
            get: {
                let flags = store.state.flags
                if flags["remove-referrers"] ?? 0 != 0 { return 3 }
                if flags["minimal-referrers"] ?? 0 != 0 { return 2 }
                if flags["remove-cross-origin-referrers"] ?? 0 != 0 { return 1 }
                return 0
            },
            set: { level in
                store.flag("remove-referrers").wrappedValue = level == 3
                store.flag("minimal-referrers").wrappedValue = level == 2
                store.flag("remove-cross-origin-referrers").wrappedValue = level == 1
            })
    }

    private func presentAsked() {
        if store.sheet == "clear" {
            store.sheet = nil
            clearing = true
        } else if store.sheet == "security_keys" {
            store.sheet = nil
            keys = true
        }
    }
}

/// DNS over HTTPS: off, the system's provider when it offers it, or one chosen.
private struct SecureDns: View {
    @EnvironmentObject var store: Store
    @State private var custom = ""

    private static let providers: [(String, String)] = [
        ("Cloudflare", "https://chrome.cloudflare-dns.com/dns-query"),
        ("Quad9", "https://dns.quad9.net/dns-query"),
        ("Mullvad", "https://dns.mullvad.net/dns-query"),
        ("NextDNS", "https://chromium.dns.nextdns.io"),
        ("AdGuard", "https://dns.adguard-dns.com/dns-query"),
    ]

    var body: some View {
        let mode = store.state.secureDns
        let templates = store.state.secureDnsTemplates
        let known = Self.providers.contains { $0.1 == templates }
        Picker(selection: Binding(
            get: { mode == "secure" ? (known ? templates : "custom") : mode },
            set: { choice in
                switch choice {
                case "off", "automatic":
                    store.set("secure_dns", choice)
                case "custom":
                    store.set("secure_dns", "secure")
                    if known { store.set("secure_dns_templates", "") }
                default:
                    store.set("secure_dns_templates", choice)
                    store.set("secure_dns", "secure")
                }
            }
        )) {
            Text("Off").tag("off")
            Text("Your network’s provider").tag("automatic")
            Divider()
            ForEach(Self.providers, id: \.1) { Text($0.0).tag($0.1) }
            Text("Custom…").tag("custom")
        } label: {
            Labelled(
                title: "Secure DNS",
                detail: "Looks up sites over an encrypted connection, so your network can’t see them.")
        }
        .disabled(store.state.secureDnsManaged)
        if mode == "secure" && !known {
            LabeledContent {
                TextField("Provider", text: $custom, prompt: Text("https://dns.example/dns-query"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .onSubmit { store.set("secure_dns_templates", custom) }
            } label: {
                Labelled(title: "Provider URL")
            }
            .onAppear { custom = templates }
        }
    }
}

struct ClearData: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    @State private var range = "hour"
    @State private var history = true
    @State private var cookies = true
    @State private var cache = true
    @State private var passwords = false
    @State private var autofill = false
    @State private var siteSettings = false
    @State private var working = false
    @State private var error: String?
    @State private var startedAt = 0

    var body: some View {
        SheetForm(
            title: "Clear Browsing Data",
            confirm: working ? "Clearing…" : "Clear", error: error,
            canConfirm: !working && (history || cookies || cache || passwords || autofill || siteSettings),
            cancel: { shown = false },
            done: clear
        ) {
            Picker("Time range", selection: $range) {
                Text("Last hour").tag("hour")
                Text("Last 24 hours").tag("day")
                Text("Last 7 days").tag("week")
                Text("Last 4 weeks").tag("month")
                Text("All time").tag("all")
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $history) { Labelled(title: "History", detail: "Pages you visited and downloads.") }
                Toggle(isOn: $cookies) { Labelled(title: "Cookies and site data", detail: "Signs you out of most sites.") }
                Toggle(isOn: $cache) { Labelled(title: "Cached images and files", detail: "Sites may load slower next time.") }
                Toggle(isOn: $passwords) { Labelled(title: "Passwords") }
                Toggle(isOn: $autofill) { Labelled(title: "Autofill form data") }
                Toggle(isOn: $siteSettings) { Labelled(title: "Site settings", detail: "Permissions you gave sites.") }
            }
            .toggleStyle(.checkbox)
        }
        .onChange(of: store.cleared) { _, count in
            if working && count > startedAt { shown = false }
        }
    }

    private func clear() {
        startedAt = store.cleared
        let reply = store.request("clear_data", [
            "range": range, "history": history, "cookies": cookies, "cache": cache,
            "passwords": passwords, "autofill": autofill, "site_settings": siteSettings,
        ])
        if reply.ok { working = true } else { error = reply.error }
    }
}
