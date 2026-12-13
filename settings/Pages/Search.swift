// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct SearchPage: View {
    @EnvironmentObject var store: Store
    /// The engine being edited; an empty id adds a new one.
    @State private var editing: Snapshot.Engine?
    @State private var showInactive = false

    var body: some View {
        let active = store.state.siteSearch.filter(\.active)
        let inactive = store.state.siteSearch.filter { !$0.active }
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
                .disabled(store.state.engineManaged)
                ToggleRow(
                    title: "Suggest as you type",
                    detail: "Your search engine sees what you type in the command bar.",
                    path: \.suggest, key: "suggest")
                FlagRow(
                    title: "Let sites add search engines",
                    detail: "Sites you search can add themselves to Site Search.",
                    flag: "disable-search-engine-collection", inverted: true)
            }
            Section {
                ForEach(store.state.engines) { engine in
                    EngineRow(engine: engine, isDefault: engine.id == store.state.engine) {
                        editing = engine
                    }
                }
            } header: {
                Header("Search Engines")
            }
            Section {
                if active.isEmpty {
                    Text("Sites you search appear here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(active) { engine in
                    EngineRow(engine: engine, isDefault: false) { editing = engine }
                }
                HStack {
                    Button("Add…") {
                        editing = Snapshot.Engine(id: "", name: "", keyword: "", canEdit: true)
                    }
                    Spacer()
                }
            } header: {
                Header("Site Search")
            } footer: {
                Footer("Type a shortcut in the command bar, then press Tab to search that site.")
            }
            if !inactive.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showInactive) {
                        ForEach(inactive) { engine in
                            EngineRow(engine: engine, isDefault: false) { editing = engine }
                        }
                    } label: {
                        Labelled(
                            title: "Turned off (\(inactive.count))",
                            detail: "Sites Stead found that Tab doesn’t search.")
                    }
                }
            }
        }
        .sheet(item: $editing) { engine in
            EngineEditor(engine: engine) { editing = nil }
        }
    }
}

private struct EngineRow: View {
    @EnvironmentObject var store: Store
    let engine: Snapshot.Engine
    let isDefault: Bool
    let edit: () -> Void

    /// The URL without template-only query parameters such as
    /// `ie={inputEncoding}`, which mean nothing to people.
    static func display(_ url: String) -> String {
        guard let q = url.firstIndex(of: "?") else { return url }
        let params = url[url.index(after: q)...]
            .split(separator: "&")
            .filter { !$0.contains("{") }
        return params.isEmpty
            ? String(url[..<q])
            : String(url[..<q]) + "?" + params.joined(separator: "&")
    }

    var body: some View {
        HStack(spacing: 8) {
            Favicon(data: engine.icon, host: URL(string: engine.url)?.host() ?? engine.keyword)
                .padding(.trailing, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(engine.name).lineLimit(1)
                    if isDefault {
                        Text("Default")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .frame(height: 16)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }
                Text(Self.display(engine.url))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(engine.keyword)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            KeyCap(text: "tab")
            Menu {
                if engine.canDefault && !isDefault {
                    Button("Make Default") { store.set("engine", engine.id) }
                }
                if engine.canEdit {
                    Button("Edit…", action: edit)
                }
                if !engine.active {
                    Button("Turn On") {
                        store.command("engine_active", ["id": engine.id, "active": true])
                    }
                } else if !isDefault && !store.state.engines.contains(where: { $0.id == engine.id }) {
                    Button("Turn Off") {
                        store.command("engine_active", ["id": engine.id, "active": false])
                    }
                }
                if engine.canRemove {
                    Divider()
                    Button("Remove…") {
                        confirm(
                            "Remove “\(engine.name)”?",
                            "The \(engine.keyword) shortcut stops working in the command bar.",
                            button: "Remove"
                        ) { store.request("engine_remove", engine.id) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 1)
    }
}

private struct EngineEditor: View {
    @EnvironmentObject var store: Store
    let engine: Snapshot.Engine
    let close: () -> Void
    @State private var name = ""
    @State private var keyword = ""
    @State private var url = ""
    @State private var error: String?

    var body: some View {
        let adding = engine.id.isEmpty
        SheetForm(
            title: adding ? "Add Site Search" : "Edit “\(engine.name)”",
            message: adding ? "Search a site straight from the command bar with its shortcut." : nil,
            confirm: adding ? "Add" : "Save", error: error,
            cancel: close,
            done: save
        ) {
            SheetField(label: "Name", prompt: "Example", text: $name)
            SheetField(label: "Shortcut", prompt: "example.com", text: $keyword)
            SheetField(label: "URL with %s in place of the search", prompt: "https://example.com/search?q=%s", text: $url)
        }
        .onAppear {
            name = engine.name
            keyword = engine.keyword
            url = engine.url
        }
    }

    private func save() {
        var fields: [String: Any] = ["name": name, "keyword": keyword, "url": url]
        if !engine.id.isEmpty { fields["id"] = engine.id }
        let reply = store.request(engine.id.isEmpty ? "engine_add" : "engine_edit", fields)
        if reply.ok { close() } else { error = reply.error }
    }
}
