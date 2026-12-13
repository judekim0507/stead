// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct ExtensionsPage: View {
    @EnvironmentObject var store: Store
    @State private var detail: String?

    var body: some View {
        Form {
            Section {
                if store.state.extensions.isEmpty {
                    Text("No extensions yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.state.extensions) { item in
                    ExtensionRow(item: item) { detail = item.id }
                }
            } header: {
                Header("Installed")
            }
            Section {
                ActionRow(
                    title: "Get extensions",
                    detail: "Add to Stead from the Chrome Web Store.",
                    button: "Open Web Store…"
                ) { store.open("https://chromewebstore.google.com/category/extensions") }
                ActionRow(
                    title: "Keyboard shortcuts",
                    detail: "Keys that open or run an extension.",
                    button: "Edit…"
                ) { store.open("chrome://extensions/shortcuts") }
            }
            Section {
                ToggleRow(
                    title: "Developer mode",
                    detail: "Load extensions from a folder and reload them as you work.",
                    path: \.developerMode, key: "developer_mode")
                if store.state.developerMode {
                    ActionRow(
                        title: "Load an unpacked extension",
                        detail: "Choose the folder with its manifest.json.",
                        button: "Load…"
                    ) { loadUnpacked() }
                }
            } header: {
                Header("Developer")
            }
        }
        .sheet(item: Binding(
            get: { detail.flatMap { id in store.state.extensions.first { $0.id == id } } },
            set: { detail = $0?.id })
        ) { item in
            ExtensionDetail(id: item.id) { detail = nil }
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
        .onChange(of: store.extensionError) { _, error in
            guard let error else { return }
            store.extensionError = nil
            let alert = NSAlert()
            alert.messageText = "The extension didn’t load"
            alert.informativeText = error
            if let window = SettingsWindow.shared.current {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }

    /// chrome://extensions/?id=… opens that extension's details.
    private func presentAsked() {
        guard let id = store.sheet else { return }
        store.sheet = nil
        if store.state.extensions.contains(where: { $0.id == id }) { detail = id }
    }

    private func loadUnpacked() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Load"
        panel.message = "Choose the folder that holds the extension’s manifest.json."
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let reply = store.request("extension_load", url.path)
            if !reply.ok { store.extensionError = reply.error }
        }
        if let window = SettingsWindow.shared.current {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(panel.runModal())
        }
    }
}

private struct ExtensionRow: View {
    @EnvironmentObject var store: Store
    let item: Snapshot.Extension
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    ExtensionIcon(path: item.icon, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.name).lineLimit(1)
                            Text(item.version)
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            if item.unpacked {
                                Text("Unpacked")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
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
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)
            Toggle(
                "",
                isOn: Binding(
                    get: { item.enabled },
                    set: { store.command("extension_enabled", ["id": item.id, "enabled": $0]) })
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!item.removable)
            .accessibilityLabel("Turn on \(item.name)")
        }
        .padding(.vertical, 2)
    }
}

/// Everything about one extension: what it can reach, and where it may run.
private struct ExtensionDetail: View {
    @EnvironmentObject var store: Store
    let id: String
    let close: () -> Void

    private var item: Snapshot.Extension? {
        store.state.extensions.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let item {
                header(item)
                Divider()
                Form {
                    if item.siteAccess != "none" {
                        Section {
                            Picker(selection: Binding(
                                get: { item.siteAccess },
                                set: { store.command("extension_site_access", ["id": id, "access": $0]) })
                            ) {
                                Text("On all sites").tag("all")
                                Text("When you click it").tag("click")
                            } label: {
                                Labelled(
                                    title: "Read and change sites",
                                    detail: item.siteAccess == "click"
                                        ? "It asks first, and runs only where you let it."
                                        : "It runs on every site it asks for.")
                            }
                            if item.siteAccess == "click" {
                                ForEach(item.sites, id: \.self) { site in
                                    LabeledContent {
                                        RemoveButton(help: "Stop allowing \(site)") {
                                            store.command("extension_site_remove", ["id": id, "site": site])
                                        }
                                    } label: {
                                        Text(site).lineLimit(1).truncationMode(.middle)
                                    }
                                }
                            }
                        } header: {
                            Header("Site Access")
                        }
                    }
                    Section {
                        if item.canIncognito {
                            Toggle(isOn: Binding(
                                get: { item.incognito },
                                set: { store.command("extension_incognito", ["id": id, "on": $0]) })
                            ) {
                                Labelled(
                                    title: "Allow in private windows",
                                    detail: "Stead can’t stop it from recording what you do there.")
                            }
                        }
                        if item.wantsFileAccess {
                            Toggle(isOn: Binding(
                                get: { item.fileAccess },
                                set: { store.command("extension_file_access", ["id": id, "on": $0]) })
                            ) {
                                Labelled(title: "Allow access to files", detail: "Pages you open from your Mac.")
                            }
                        }
                        if item.permissions.isEmpty {
                            Text("It needs no special permissions.")
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("It can")
                                    .foregroundStyle(.secondary)
                                ForEach(item.permissions, id: \.self) { permission in
                                    Label {
                                        Text(permission).fixedSize(horizontal: false, vertical: true)
                                    } icon: {
                                        Image(systemName: "checkmark.shield")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Header("Permissions")
                    }
                    Section {
                        if item.unpacked {
                            LabeledContent {
                                HStack {
                                    Button("Show in Finder") {
                                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: item.path)
                                    }
                                    Button("Reload") { store.command("extension_reload", id) }
                                }
                            } label: {
                                Labelled(title: "Loaded from a folder", detail: item.path)
                            }
                        } else if item.webStore {
                            ActionRow(title: "From the Chrome Web Store", button: "View…") {
                                store.open("https://chromewebstore.google.com/detail/\(id)")
                                close()
                            }
                        }
                        LabeledContent("ID") {
                            Text(id)
                                .font(.system(size: 11).monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    } header: {
                        Header("Source")
                    }
                }
                .formStyle(.grouped)
                Divider()
                footer(item)
            }
        }
        .frame(width: 460, height: 470)
    }

    private func header(_ item: Snapshot.Extension) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ExtensionIcon(path: item.icon, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.name).font(.system(size: 15, weight: .bold))
                    Text(item.version).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                if !item.description.isEmpty {
                    Text(item.description)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Toggle(
                "",
                isOn: Binding(
                    get: { item.enabled },
                    set: { store.command("extension_enabled", ["id": id, "enabled": $0]) })
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!item.removable)
        }
        .padding(20)
    }

    private func footer(_ item: Snapshot.Extension) -> some View {
        HStack {
            if item.removable {
                Button("Remove…") {
                    confirm(
                        "Remove “\(item.name)”?", "Its data and settings are removed from Stead too.",
                        button: "Remove",
                        icon: NSImage(contentsOfFile: item.icon) ?? NSApp.applicationIconImage
                    ) {
                        if store.request("remove_extension", id).ok { close() }
                    }
                }
            }
            Spacer()
            if item.options {
                Button("Options") {
                    store.command("extension_options", id)
                    close()
                }
            }
            Button("Done", action: close)
                .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }
}

private struct ExtensionIcon: View {
    let path: String
    var size: CGFloat

    var body: some View {
        Group {
            if let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Tile(symbol: "puzzlepiece.extension.fill", size: size)
            }
        }
        .frame(width: size, height: size)
    }
}
