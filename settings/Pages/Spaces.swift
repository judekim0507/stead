// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// A space's color, by the name Chromium keeps. The sidebar's dots and
/// these pages use the same ones.
enum SpaceColor: String, CaseIterable, Identifiable {
    case gray, green, blue, purple, yellow, pink, red, orange

    var id: String { rawValue }

    /// "" and names this version doesn't know are gray.
    init(named name: String) {
        self = SpaceColor(rawValue: name) ?? .gray
    }

    var title: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .gray: Self.rgb(0x4A4A4E)
        case .green: Self.rgb(0x0E8F5F)
        case .blue: Self.rgb(0x0A7CC2)
        case .purple: Self.rgb(0x6259B0)
        case .yellow: Self.rgb(0xD08C00)
        case .pink: Self.rgb(0xC85C78)
        case .red: Self.rgb(0xD9475A)
        case .orange: Self.rgb(0xD75A26)
        }
    }

    private static func rgb(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// A space's dot. A hairline keeps gray visible on a dark window.
struct SpaceDot: View {
    let color: String
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .fill(SpaceColor(named: color).color)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// "Personal", "Personal and Work", "Personal, Work and School".
private func spaceNames(_ spaces: [Snapshot.SpaceItem]) -> String {
    ListFormatter.localizedString(byJoining: spaces.map { $0.name.isEmpty ? "Space" : $0.name })
}

// MARK: - Spaces

/// Every space, in the sidebar's order: each opens its own page, and a drag
/// or its menu reorders them. A new space shares another's data or keeps
/// its own.
struct SpacesPage: View {
    @EnvironmentObject var store: Store
    @State private var creating = false
    @State private var removing: Snapshot.SpaceItem?
    @State private var error: String?

    var body: some View {
        let spaces = store.state.spaces
        Form {
            Section {
                ForEach(Array(spaces.enumerated()), id: \.element.id) { index, space in
                    SpaceListRow(space: space, sharing: store.sharing(space)) {
                        store.showSpace(space)
                    }
                    .draggable(space.id) {
                        HStack(spacing: 8) {
                            SpaceDot(color: space.color)
                            Text(space.name)
                        }
                        .padding(8)
                    }
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, id != space.id,
                              spaces.contains(where: { $0.id == id })
                        else { return false }
                        // Lands where this one is: after it when dragged
                        // down, before it when dragged up.
                        store.command("space_move", ["id": id, "index": index])
                        return true
                    }
                    .contextMenu {
                        Button("Move Up") {
                            store.command("space_move", ["id": space.id, "index": index - 1])
                        }
                        .disabled(index == 0)
                        Button("Move Down") {
                            store.command("space_move", ["id": space.id, "index": index + 1])
                        }
                        .disabled(index + 1 >= spaces.count)
                        Divider()
                        Button("Delete…", role: .destructive) { removing = space }
                    }
                }
            } header: {
                Text("Each space keeps its own tabs. A space can share its history, passwords, extensions and sign-ins with others, or keep its own.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            } footer: {
                VStack(alignment: .trailing, spacing: 8) {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button("New Space…") { creating = true }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 6)
            }
        }
        .sheet(isPresented: $creating) { NewSpaceSheet(shown: $creating) }
        .deletingSpace($removing, error: $error)
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
    }

    /// Search's "New Space" opens the sheet straight away.
    private func presentAsked() {
        if store.sheet == "new" {
            store.sheet = nil
            creating = true
        }
    }
}

/// One space in the list: its dot and name, whom it shares data with, and
/// the way to its page.
private struct SpaceListRow: View {
    let space: Snapshot.SpaceItem
    let sharing: [Snapshot.SpaceItem]
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .help("Drag to reorder")
                SpaceDot(color: space.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(space.name.isEmpty ? "Space" : space.name)
                        .lineLimit(1)
                    if !sharing.isEmpty {
                        Text("Shares data with \(spaceNames(sharing))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(space.name)
    }
}

// MARK: - A space

/// One space: its name and color, the spaces it shares data with, and the
/// settings of that data: privacy, passwords, extensions, websites and
/// library, each a page of its own.
struct SpacePage: View {
    @EnvironmentObject var store: Store
    @State private var editing = false
    @State private var importing = false
    @State private var removing: Snapshot.SpaceItem?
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
                    SpaceDot(color: space?.color ?? "", size: 28)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.system(size: 17, weight: .semibold))
                            .lineLimit(1)
                        Text(sharing.isEmpty
                            ? "Its own history, passwords, extensions and sign-ins."
                            : "Shares history, passwords, extensions and sign-ins with \(spaceNames(sharing)).")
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
            } footer: {
                if !sharing.isEmpty { Footer("Shared with \(spaceNames(sharing)).") }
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
                    Button("Delete \(name)…", role: .destructive) { removing = space }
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
            if let space { EditSpaceSheet(shown: $editing, space: space) }
        }
        .sheet(isPresented: $importing) { ImportSheet(shown: $importing) }
        .deletingSpace($removing, error: $error) { store.page = .spaces }
    }
}

// MARK: - Deleting

extension View {
    /// Asks before deleting `space`. One that shares its data leaves it to
    /// the others; the last on its data takes the data with it.
    func deletingSpace(
        _ space: Binding<Snapshot.SpaceItem?>, error: Binding<String?>,
        deleted: @escaping () -> Void = {}
    ) -> some View {
        modifier(DeleteSpace(space: space, error: error, deleted: deleted))
    }
}

private struct DeleteSpace: ViewModifier {
    @EnvironmentObject var store: Store
    @Binding var space: Snapshot.SpaceItem?
    @Binding var error: String?
    let deleted: () -> Void

    func body(content: Content) -> some View {
        let name = space.map { $0.name.isEmpty ? "Space" : $0.name } ?? "Space"
        let sharing = space.map(store.sharing) ?? []
        content.confirmationDialog(
            "Delete “\(name)”?",
            isPresented: Binding(get: { space != nil }, set: { if !$0 { space = nil } })
        ) {
            Button(sharing.isEmpty ? "Delete Space and Its Data" : "Delete Space", role: .destructive) {
                guard let doomed = space else { return }
                let reply = sharing.isEmpty
                    ? store.request("profile_delete", doomed.profile)
                    : store.request("space_remove", ["id": doomed.id])
                space = nil
                if reply.ok {
                    error = nil
                    deleted()
                } else {
                    error = reply.error
                }
            }
        } message: {
            if sharing.isEmpty {
                Text("Its windows close, and its history, passwords, bookmarks and settings are erased from this Mac.")
            } else {
                Text("Its tabs move to \(sharing[0].name). Its data stays, shared with \(spaceNames(sharing)).")
            }
        }
    }
}

// MARK: - Sheets

/// The colors to pick from, the chosen one ringed.
private struct ColorPicker: View {
    @Binding var color: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Color")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(SpaceColor.allCases) { item in
                    let chosen = SpaceColor(named: color) == item
                    Button {
                        color = item.rawValue
                    } label: {
                        SpaceDot(color: item.rawValue, size: 26)
                            .padding(3)
                            .overlay(Circle().strokeBorder(chosen ? item.color : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .help(item.title)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
    }
}

/// Making a space: its name, its color, and whether it shares another
/// space's data or keeps its own. Sharing is settled here, once: a space's
/// data can't move later.
struct NewSpaceSheet: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    /// Chromium's "Add Profile…" asks for a space with its own data.
    var startSharing = true
    @State private var name = ""
    @State private var color = SpaceColor.blue.rawValue
    @State private var share = true
    /// The space whose data it shares.
    @State private var with: String?
    @State private var error: String?

    var body: some View {
        let spaces = store.state.spaces
        SheetForm(
            title: "New Space",
            message: "A space keeps its own tabs, so you can keep work, school and the rest apart.",
            confirm: "Create Space", error: error,
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty && (!share || with != nil),
            cancel: { shown = false },
            done: save
        ) {
            SheetField(label: "Name", prompt: "Space Name", text: $name)
            ColorPicker(color: $color)
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $share) {
                    Labelled(
                        title: "Share data with another space",
                        detail: share
                            ? "It shares history, passwords, extensions and sign-ins with the space you choose, and opens beside it in the same window."
                            : "It keeps its own history, passwords, extensions and sign-ins, and opens in a new window.")
                }
                .toggleStyle(.switch)
                .disabled(spaces.isEmpty)
                if share {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(spaces) { space in
                                choice(space)
                                if space.id != spaces.last?.id { Divider() }
                            }
                        }
                    }
                    .frame(maxHeight: 176)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                }
                Text("You can’t change this later.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04)))
        }
        .onAppear {
            // Shares with the space on show, or the first, by default.
            let mine = spaces.first { $0.profile == store.shownProfile?.path }
            with = (mine ?? spaces.first)?.id
            share = startSharing && with != nil
            // A color no space has yet, so the new one stands out.
            let used = Set(spaces.map { SpaceColor(named: $0.color) })
            color = (SpaceColor.allCases.first { $0 != .gray && !used.contains($0) } ?? .blue).rawValue
        }
    }

    private func choice(_ space: Snapshot.SpaceItem) -> some View {
        let chosen = with == space.id
        return Button {
            with = space.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(chosen ? Color.accentColor : .secondary)
                Text(space.name.isEmpty ? "Space" : space.name)
                    .lineLimit(1)
                Spacer(minLength: 8)
                SpaceDot(color: space.color)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func save() {
        let profile = share ? store.state.spaces.first { $0.id == with }?.profile ?? "" : ""
        let reply = store.request("space_add", ["name": name, "color": color, "share": profile])
        if reply.ok { shown = false } else { error = reply.error }
    }
}

/// Renaming a space and changing its color. Its data stays where it is.
private struct EditSpaceSheet: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    let space: Snapshot.SpaceItem
    @State private var name = ""
    @State private var color = ""
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: "Edit Space", confirm: "Save", error: error,
            canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: { shown = false },
            done: save
        ) {
            SheetField(label: "Name", prompt: "Space Name", text: $name)
            ColorPicker(color: $color)
        }
        .onAppear {
            name = space.name
            color = SpaceColor(named: space.color).rawValue
        }
    }

    private func save() {
        let reply = store.request("space_update", ["id": space.id, "name": name, "color": color])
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
