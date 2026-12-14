// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bookmarks, a folder at a time as in the Finder: opened, searched,
/// edited, added and removed. Chromium answers for one folder each time.
struct BookmarksPage: View {
    @EnvironmentObject var store: Store
    @State private var folder: String?
    @State private var path: [Crumb] = []
    @State private var items: [Item] = []
    @State private var loaded = false
    @State private var query = ""
    @State private var editing: Edit?
    @State private var removing: Item?
    @State private var folders: [(id: String, title: String, depth: Int)] = []
    @State private var exported: Store.Exported?

    struct Crumb: Identifiable, Equatable {
        var id: String
        var title: String
    }

    struct Item: Identifiable, Equatable {
        var id: String
        var title: String
        var url: String?
        var folder: Bool
        var count: Int
        var icon: Data?
    }

    /// The sheet: a bookmark or folder to change, or a new one in `parent`.
    struct Edit: Identifiable {
        var item: Item?
        var parent: String?
        var folder: Bool
        var id: String { item?.id ?? "new-\(folder)" }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Form {
            Section {
                FilterField(text: $query, prompt: "Search bookmarks", takesFocus: true)
                ActionRow(
                    title: "Export bookmarks",
                    detail: "Saves them as an HTML file other browsers can import.",
                    button: "Export…"
                ) { export() }
            }
            if !searching, !path.isEmpty {
                Section {
                    breadcrumbs
                }
            }
            Section {
                if !loaded {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Spacer()
                    }
                } else if items.isEmpty {
                    Text(searching ? "No bookmarks match “\(query)”." : "This folder is empty.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                ForEach(items) { item in
                    row(item)
                }
            } footer: {
                if let folder, !searching {
                    HStack {
                        Spacer()
                        Button("New Folder…") { editing = Edit(parent: folder, folder: true) }
                        Button("Add Bookmark…") { editing = Edit(parent: folder, folder: false) }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: store.bookmarksChanged) { _, _ in load() }
        .onChange(of: store.bookmarksExported) { _, result in exported = result }
        .alert(
            exported?.ok == true ? "Bookmarks exported" : "Bookmarks weren’t exported",
            isPresented: Binding(get: { exported != nil }, set: { if !$0 { exported = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(exported?.ok == true
                ? "Other browsers can import the file from their bookmarks settings."
                : "Stead couldn’t write the file. Try another folder.")
        }
        .onChange(of: folder) { _, _ in load() }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { load() }
        }
        .sheet(item: $editing) { edit in
            BookmarkEditor(edit: edit) { editing = nil }
        }
        .confirmationDialog(
            removing?.folder == true ? "Delete this folder?" : "Delete this bookmark?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { item in
            Button("Delete", role: .destructive) { store.command("bookmark_remove", item.id) }
        } message: { item in
            Text(item.folder
                ? "“\(item.title)” and the \(item.count == 1 ? "1 item" : "\(item.count) items") in it go."
                : "“\(item.title)” goes from your bookmarks.")
        }
    }

    private var breadcrumbs: some View {
        HStack(spacing: 4) {
            Button {
                folder = nil
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .help("All bookmarks")
            Button("Bookmarks") { folder = nil }
                .buttonStyle(.borderless)
            ForEach(path) { crumb in
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                if crumb == path.last {
                    Text(crumb.title).fontWeight(.semibold).lineLimit(1)
                } else {
                    Button(crumb.title) { folder = crumb.id }
                        .buttonStyle(.borderless)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        let top = folder == nil && !searching
        HStack(spacing: 10) {
            if item.folder {
                Image(systemName: "folder.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor.opacity(0.85))
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            } else {
                Favicon(data: item.icon, host: host(item.url))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.isEmpty ? host(item.url) : item.title).lineLimit(1)
                Text(item.folder ? (item.count == 1 ? "1 item" : "\(item.count) items") : host(item.url))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if !top {
                Button {
                    editing = Edit(item: item, folder: item.folder)
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help("Edit")
                RemoveButton(help: "Delete \(item.title)") { removing = item }
            }
            if item.folder {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { activate(item) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.title.isEmpty ? host(item.url) : item.title)
        .accessibilityAction { activate(item) }
        .help(item.url ?? "")
        .contextMenu {
            Button(item.folder ? "Show" : "Open") { activate(item) }
            if let url = item.url {
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                }
            }
            if !top {
                Divider()
                Button("Edit…") { editing = Edit(item: item, folder: item.folder) }
                Menu("Move To") {
                    ForEach(folders, id: \.id) { target in
                        Button(String(repeating: "    ", count: target.depth) + target.title) {
                            store.command("bookmark_move", ["id": item.id, "parent": target.id])
                        }
                        .disabled(target.id == folder || target.id == item.id)
                    }
                }
                Button("Delete") { removing = item }
            }
        }
    }

    private func activate(_ item: Item) {
        if item.folder {
            query = ""
            folder = item.id
        } else if let url = item.url {
            store.open(url)
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Stead Bookmarks.html"
        panel.prompt = "Export"
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            store.command("bookmarks_export", url.path)
        }
        if let window = SettingsWindow.shared.current {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }

    private func host(_ url: String?) -> String {
        guard let url else { return "" }
        let host = URL(string: url)?.host() ?? url
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func load() {
        var args: [String: Any] = [:]
        if let folder { args["folder"] = folder }
        if searching { args["query"] = query }
        let reply = store.request("bookmarks_list", args)
        loaded = reply.values["loaded"] as? Bool ?? false
        guard loaded else { return }
        items = (reply.values["items"] as? [[String: Any]] ?? []).map {
            Item(
                id: $0["id"] as? String ?? "",
                title: $0["title"] as? String ?? "",
                url: $0["url"] as? String,
                folder: $0["folder"] as? Bool ?? false,
                count: $0["count"] as? Int ?? 0,
                icon: ($0["icon"] as? String).flatMap { Data(base64Encoded: $0) })
        }
        path = (reply.values["path"] as? [[String: Any]] ?? []).map {
            Crumb(id: $0["id"] as? String ?? "", title: $0["title"] as? String ?? "")
        }
        folders = (store.request("bookmark_folders").values["folders"] as? [[String: Any]] ?? []).map {
            ($0["id"] as? String ?? "", $0["title"] as? String ?? "", $0["depth"] as? Int ?? 0)
        }
        // A folder deleted elsewhere: back to the top.
        if folder != nil, path.isEmpty, !searching { folder = nil }
    }
}

private struct BookmarkEditor: View {
    @EnvironmentObject var store: Store
    let edit: BookmarksPage.Edit
    let close: () -> Void
    @State private var title = ""
    @State private var url = ""
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: edit.item == nil ? (edit.folder ? "New Folder" : "Add Bookmark")
                : (edit.folder ? "Edit Folder" : "Edit Bookmark"),
            confirm: edit.item == nil ? "Add" : "Save",
            error: error,
            canConfirm: edit.folder ? !title.trimmingCharacters(in: .whitespaces).isEmpty
                : !url.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: close,
            done: save
        ) {
            SheetField(label: "Name", text: $title)
            if !edit.folder {
                SheetField(label: "Address", prompt: "example.com", text: $url)
            }
        }
        .onAppear {
            title = edit.item?.title ?? ""
            url = edit.item?.url ?? ""
        }
    }

    private func save() {
        var args: [String: Any] = ["title": title.trimmingCharacters(in: .whitespaces)]
        if !edit.folder { args["url"] = url.trimmingCharacters(in: .whitespaces) }
        let reply: Reply
        if let item = edit.item {
            args["id"] = item.id
            reply = store.request("bookmark_edit", args)
        } else {
            args["parent"] = edit.parent ?? ""
            reply = store.request("bookmark_add", args)
        }
        if reply.ok { close() } else { error = reply.error }
    }
}
