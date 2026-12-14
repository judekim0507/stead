// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// One profile: its name and picture, and everything that's its own, its
/// privacy, passwords, extensions, websites and library, each a page of
/// its own. What every profile shares sits outside, in the sidebar.
struct ProfilePage: View {
    @EnvironmentObject var store: Store
    @State private var editing = false
    @State private var importing = false
    @State private var deleting = false
    @State private var error: String?

    /// The permissions people look for most, straight from here.
    private static let permissions = ["notifications", "camera", "microphone", "location", "popups"]

    var body: some View {
        let profile = store.shownProfile
        let name = profile.map { $0.name.isEmpty ? "Profile" : $0.name } ?? "Profile"
        Form {
            Section {
                HStack(spacing: 14) {
                    ProfileAvatar(name: name, png: profile?.avatarPng ?? "", size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.system(size: 17, weight: .semibold))
                            .lineLimit(1)
                        Text("Its own history, passwords, extensions and sign-ins.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Edit…") { editing = true }
                }
                .padding(.vertical, 4)
                if let profile {
                    ActionRow(
                        title: "Open a window",
                        detail: "Browse as \(name) in a new window.",
                        button: "Open"
                    ) { store.command("profile_open", profile.path) }
                }
            }
            Section {
                PageLink(page: .privacy, detail: "Cookies, tracking, HTTPS and clearing data.")
                PageLink(page: .passwords, detail: "Saved sign-ins and passkeys.")
                PageLink(page: .autofill, detail: "Addresses and payment methods.")
                PageLink(page: .extensions, detail: "Add-ons for this profile.")
            }
            Section {
                PageLink(page: .sites, title: "All Websites", detail: "Permissions, data and link handlers.")
                ForEach(Self.permissions, id: \.self) { id in
                    if let kind = SiteKind.named(id) {
                        PageLink(symbol: kind.symbol, title: kind.title) {
                            store.page = .sites
                            store.site = kind.id
                        }
                    }
                }
            } header: {
                Header("Permissions")
            }
            Section {
                PageLink(page: .history)
                PageLink(page: .bookmarks)
                PageLink(page: .downloads)
            } header: {
                Header("Library")
            }
            Section {
                ActionRow(
                    title: "Import browsing data",
                    detail: "Bookmarks, history and passwords from Chrome, Arc, Safari and other browsers.",
                    button: "Import…"
                ) { importing = true }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Delete \(name)…", role: .destructive) { deleting = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    Spacer()
                }
                .padding(.vertical, 2)
            } footer: {
                if let error { Footer(error) }
            }
        }
        .sheet(isPresented: $editing) { RenameProfile(shown: $editing) }
        .sheet(isPresented: $importing) { ImportSheet(shown: $importing) }
        .confirmationDialog("Delete \(name)?", isPresented: $deleting) {
            Button("Delete \(name)", role: .destructive) {
                guard let profile else { return }
                let reply = store.request("profile_delete", profile.path)
                if reply.ok {
                    error = nil
                    store.page = .general
                } else {
                    error = reply.error
                }
            }
        } message: {
            Text("Its windows close, and its history, passwords, bookmarks and settings are erased from this Mac.")
        }
    }
}

/// A row that opens a page, as System Settings' rows do.
struct PageLink: View {
    @EnvironmentObject var store: Store
    let symbol: String
    let title: String
    var detail: String?
    let action: (() -> Void)?
    private let page: Page?

    init(page: Page, title: String? = nil, detail: String? = nil) {
        self.page = page
        self.symbol = page.symbol
        self.title = title ?? page.title
        self.detail = detail
        self.action = nil
    }

    init(symbol: String, title: String, detail: String? = nil, action: @escaping () -> Void) {
        self.page = nil
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.action = action
    }

    var body: some View {
        Button {
            if let action {
                action()
            } else if let page {
                store.page = page
                store.site = nil
            }
        } label: {
            HStack(spacing: 10) {
                Tile(symbol: symbol, size: 22)
                Labelled(title: title, detail: detail)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
