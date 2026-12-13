// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct ExtensionsPage: View {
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
        let id = item.id
        confirm(
            "Remove “\(item.name)”?", "Its data and settings are removed from Stead too.",
            button: "Remove",
            icon: NSImage(contentsOfFile: item.icon) ?? NSApp.applicationIconImage
        ) { Store.shared.request("remove_extension", id) }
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
