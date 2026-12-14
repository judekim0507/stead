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
    /// The space being renamed, or a new one's sheet (an empty id).
    @State private var naming: Snapshot.SpaceItem?
    @State private var removing: Snapshot.SpaceItem?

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
            if let profile {
                let spaces = store.state.spaces.filter { $0.profile == profile.path }
                Section {
                    ForEach(Array(spaces.enumerated()), id: \.element.id) { index, space in
                        SpaceRow(
                            space: space,
                            canMoveUp: index > 0,
                            canMoveDown: index + 1 < spaces.count,
                            canDelete: spaces.count > 1,
                            rename: { naming = space },
                            move: { move(space, by: $0, among: spaces) },
                            delete: { removing = space })
                    }
                    Button {
                        naming = Snapshot.SpaceItem(id: "", name: "", profile: profile.path)
                    } label: {
                        Label("New Space", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Header("Spaces")
                } footer: {
                    Footer("Each space keeps its own tabs. Spaces in \(name) share its history, passwords, extensions and sign-ins. Swipe across the sidebar to move between them.")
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
        .sheet(item: $naming) { space in SpaceNameSheet(space: space) { naming = nil } }
        .confirmationDialog(
            "Delete “\(removing?.name ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
        ) {
            Button("Delete Space", role: .destructive) {
                guard let space = removing else { return }
                let reply = store.request("space_remove", ["id": space.id])
                error = reply.ok ? nil : reply.error
                removing = nil
            }
        } message: {
            Text("Its tabs move to another space in \(name).")
        }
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

extension ProfilePage {
    /// Swaps places with its neighbour in the profile's spaces.
    private func move(_ space: Snapshot.SpaceItem, by delta: Int, among spaces: [Snapshot.SpaceItem]) {
        guard let at = spaces.firstIndex(of: space), spaces.indices.contains(at + delta),
              let index = store.state.spaces.firstIndex(of: spaces[at + delta])
        else { return }
        store.command("space_move", ["id": space.id, "index": index])
    }
}

/// One of a profile's spaces: its name, and a menu to rename, move or
/// delete it (also on a right click).
private struct SpaceRow: View {
    let space: Snapshot.SpaceItem
    let canMoveUp: Bool
    let canMoveDown: Bool
    let canDelete: Bool
    let rename: () -> Void
    let move: (Int) -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(.secondary)
                .frame(width: 6, height: 6)
                .frame(width: 22)
            Text(space.name)
                .lineLimit(1)
            Spacer(minLength: 8)
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Actions for \(space.name)")
        }
        .contentShape(Rectangle())
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Rename…", action: rename)
        Divider()
        Button("Move Up") { move(-1) }.disabled(!canMoveUp)
        Button("Move Down") { move(1) }.disabled(!canMoveDown)
        Divider()
        Button("Delete…", role: .destructive, action: delete).disabled(!canDelete)
    }
}

/// Naming a new space (an empty id) or renaming one.
private struct SpaceNameSheet: View {
    @EnvironmentObject var store: Store
    let space: Snapshot.SpaceItem
    let close: () -> Void
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: space.id.isEmpty ? "New Space" : "Rename Space",
            message: space.id.isEmpty ? "It shares this profile’s history, passwords and sign-ins, with tabs of its own." : nil,
            confirm: space.id.isEmpty ? "Create" : "Rename", error: error,
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: close,
            done: save
        ) {
            SheetField(label: "Name", text: $name)
        }
        .onAppear { name = space.name }
    }

    private func save() {
        let reply = space.id.isEmpty
            ? store.request("space_add", ["name": name, "share": space.profile])
            : store.request("space_update", ["id": space.id, "name": name])
        if reply.ok { close() } else { error = reply.error }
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
