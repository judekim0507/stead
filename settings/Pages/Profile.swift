// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// One space: its name and icon, the spaces it shares data with, and the
/// settings of that data (its profile's): privacy, passwords, extensions,
/// websites and library, each a page of its own. What every space shares
/// sits outside, in the sidebar.
struct ProfilePage: View {
    @EnvironmentObject var store: Store
    @State private var editing = false
    @State private var importing = false
    @State private var deleting = false
    @State private var error: String?

    /// The permissions people look for most, straight from here.
    private static let permissions = ["notifications", "camera", "microphone", "location", "popups"]

    var body: some View {
        let space = store.shownSpace
        let name = space.map { $0.name.isEmpty ? "Space" : $0.name } ?? "Space"
        let sharing = space.map(store.sharing) ?? []
        Form {
            Section {
                HStack(spacing: 14) {
                    if let space { SpaceGlyph(space: space, size: 48) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.system(size: 17, weight: .semibold))
                            .lineLimit(1)
                        Text(sharing.isEmpty
                            ? "Its own history, passwords, extensions and sign-ins."
                            : "Shares history, passwords, extensions and sign-ins with \(ListFormatter.localizedString(byJoining: sharing.map(\.name))).")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Edit…") { editing = true }
                        .disabled(space == nil)
                }
                .padding(.vertical, 4)
            }
            Section {
                PageLink(page: .privacy, detail: "Cookies, tracking, HTTPS and clearing data.")
                PageLink(page: .passwords, detail: "Saved sign-ins and passkeys.")
                PageLink(page: .autofill, detail: "Addresses and payment methods.")
                PageLink(page: .extensions, detail: "Add-ons for this space.")
            } header: {
                Header(sharing.isEmpty ? "Data" : "Shared data")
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
                if let space {
                    ActionRow(
                        title: "Open in a new window",
                        detail: "Browse in \(name) beside this window.",
                        button: "Open"
                    ) { store.command("profile_open", space.profile) }
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button(sharing.isEmpty ? "Delete \(name) and Its Data…" : "Delete \(name)…",
                           role: .destructive) { deleting = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .disabled(space == nil)
                    Spacer()
                }
                .padding(.vertical, 2)
            } footer: {
                if let error { Footer(error) }
            }
        }
        .sheet(isPresented: $editing) {
            if let space { SpaceSheet(shown: $editing, editing: space) }
        }
        .sheet(isPresented: $importing) { ImportSheet(shown: $importing) }
        .confirmationDialog("Delete \(name)?", isPresented: $deleting) {
            Button(sharing.isEmpty ? "Delete \(name) and Its Data" : "Delete \(name)", role: .destructive) {
                guard let space else { return }
                let reply = sharing.isEmpty
                    ? store.request("profile_delete", space.profile)
                    : store.request("space_remove", ["id": space.id])
                if reply.ok {
                    error = nil
                    store.page = .general
                } else {
                    error = reply.error
                }
            }
        } message: {
            if let other = sharing.first {
                Text("Its tabs move to \(other.name). Its history, passwords and settings stay, shared with \(other.name).")
            } else {
                Text("Its windows close, and its history, passwords, bookmarks and settings are erased from this Mac.")
            }
        }
    }
}

/// A space's icon: its emoji on a tile, or its initial.
struct SpaceGlyph: View {
    let icon: String
    let name: String
    var size: CGFloat = 20

    init(space: Snapshot.SpaceItem, size: CGFloat = 20) {
        self.icon = space.icon
        self.name = space.name
        self.size = size
    }

    init(icon: String, name: String, size: CGFloat = 20) {
        self.icon = icon
        self.name = name
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            if icon.isEmpty {
                shape.fill(LinearGradient(
                    colors: [Color(white: 0.55), Color(white: 0.36)],
                    startPoint: .top, endPoint: .bottom))
                Text(String(name.first ?? "S").uppercased())
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                shape.fill(Color.primary.opacity(0.07))
                Text(icon)
                    .font(.system(size: size * 0.64))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Making a space, or, `editing`, renaming one and changing its icon. A new
/// space either shares another's data or gets its own.
struct SpaceSheet: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    var editing: Snapshot.SpaceItem?
    @State private var name = ""
    @State private var icon = ""
    /// The profile path whose data it shares; empty for its own.
    @State private var share = ""
    @State private var error: String?

    static let icons = [
        "🏠", "💼", "🎓", "🎨", "🎮", "🎵", "📚", "✈️", "🛒", "💡", "🧪", "🌱", "⚽️", "🍳",
        "💰", "❤️", "⭐️", "🔥", "🌙", "☀️", "🐶", "🚀", "📷", "🧘", "🛠️", "📰",
    ]

    var body: some View {
        SheetForm(
            title: editing == nil ? "New Space" : "Edit Space",
            message: editing == nil
                ? "A space keeps its own tabs. It can share history, passwords, extensions and sign-ins with other spaces, or keep its own."
                : nil,
            confirm: editing == nil ? "Create" : "Save", error: error,
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: { shown = false },
            done: save
        ) {
            SheetField(label: "Name", text: $name)
            VStack(alignment: .leading, spacing: 6) {
                Text("Icon")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 9), spacing: 6) {
                    choice("", label: "Initial") { SpaceGlyph(icon: "", name: name, size: 30) }
                    ForEach(Self.icons, id: \.self) { item in
                        choice(item, label: item) { SpaceGlyph(icon: item, name: name, size: 30) }
                    }
                }
            }
            if editing == nil {
                Picker("Data", selection: $share) {
                    Text("Its own").tag("")
                    let groups = Dictionary(grouping: store.state.spaces, by: \.profile)
                    let order = store.state.spaces.map(\.profile).reduce(into: [String]()) { list, path in
                        if !list.contains(path) { list.append(path) }
                    }
                    ForEach(order, id: \.self) { path in
                        Text("Shared with \(ListFormatter.localizedString(byJoining: (groups[path] ?? []).map(\.name)))")
                            .tag(path)
                    }
                }
                Text(share.isEmpty
                    ? "Its own history, passwords, extensions and sign-ins. It opens in a new window."
                    : "Signed in to the same sites, with the same extensions and history.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            if let editing {
                name = editing.name
                icon = editing.icon
            }
        }
    }

    private func choice<Content: View>(
        _ value: String, label: String, @ViewBuilder content: () -> Content
    ) -> some View {
        Button {
            icon = value
        } label: {
            content()
                .padding(2)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(
                        icon == value ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(icon == value ? .isSelected : [])
    }

    private func save() {
        let reply = if let editing {
            store.request("space_update", ["id": editing.id, "name": name, "icon": icon])
        } else {
            store.request("space_add", ["name": name, "icon": icon, "share": share])
        }
        if reply.ok { shown = false } else { error = reply.error }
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
