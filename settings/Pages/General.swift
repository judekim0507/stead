// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct GeneralPage: View {
    @EnvironmentObject var store: Store
    @State private var adding = false
    @State private var importing = false

    var body: some View {
        Form {
            Section(header: Header("Default Browser")) {
                if store.state.defaultBrowser == "yes" {
                    LabeledContent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } label: {
                        Labelled(title: "Stead is your default browser")
                    }
                } else {
                    ActionRow(
                        title: "Stead isn’t your default browser",
                        detail: "Links you open in other apps go to your default browser.",
                        button: "Make Default"
                    ) { store.command("make_default") }
                }
            }
            Section(header: Header("On Launch")) {
                Picker(selection: store.binding(\.startup, "startup")) {
                    Text("Windows from last time").tag("restore")
                    Text("A new tab").tag("new_tab")
                    Text("Specific pages").tag("urls")
                } label: {
                    Labelled(title: "Open with")
                }
                if store.state.startup == "urls" {
                    ForEach(Array(store.state.startupUrls.enumerated()), id: \.offset) { index, url in
                        LabeledContent {
                            RemoveButton { store.command("startup_remove", index) }
                        } label: {
                            Text(url)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    HStack {
                        Button("Add Page…") { adding = true }
                        Button("Use Open Pages") { store.command("startup_use_open") }
                        Spacer()
                    }
                }
            }
            Section(header: Header("Downloads")) {
                LabeledContent {
                    HStack(spacing: 8) {
                        FolderLabel(path: store.state.downloadDir)
                        Button("Change…") { chooseFolder() }
                    }
                } label: {
                    Labelled(title: "Save files to")
                }
                ToggleRow(title: "Ask where to save each file", path: \.askDownload, key: "ask_download")
                if store.state.autoOpen {
                    ActionRow(
                        title: "Some file types open automatically",
                        detail: "You chose to open these right after downloading.",
                        button: "Clear"
                    ) { store.command("clear_auto_open") }
                }
            }
            Section(header: Header("Import")) {
                ActionRow(
                    title: "Bring over bookmarks and history",
                    detail: "From Chrome, Arc, Brave, Firefox, Safari and other browsers, or a bookmarks file.",
                    button: "Import…"
                ) { importing = true }
            }
            Section(header: Header("Quitting")) {
                ToggleRow(
                    title: "Ask before quitting with ⌘Q",
                    detail: "Hold ⌘Q to quit, so a stray press doesn’t close every window.",
                    path: \.confirmQuit, key: "confirm_quit")
            }
        }
        .sheet(isPresented: $adding) {
            AddStartupPage(shown: $adding)
        }
        .sheet(isPresented: $importing) {
            ImportSheet(shown: $importing)
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
    }

    private func presentAsked() {
        if store.sheet == "import" {
            store.sheet = nil
            importing = true
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: store.state.downloadDir)
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url {
                store.set("download_dir", url.path)
            }
        }
        if let window = SettingsWindow.shared.current {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(panel.runModal())
        }
    }
}

private struct AddStartupPage: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    @State private var url = ""
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: "Add a Page", message: "Stead opens it each time it launches.",
            confirm: "Add", error: error,
            canConfirm: !url.trimmingCharacters(in: .whitespaces).isEmpty,
            cancel: { shown = false },
            done: {
                let reply = store.request("startup_add", url)
                if reply.ok { shown = false } else { error = reply.error }
            }
        ) {
            SheetField(label: "Address", prompt: "example.com", text: $url)
        }
    }
}
