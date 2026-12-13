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
    @State private var addingLanguage = false
    @State private var addingProfile = false
    @State private var deleting: Snapshot.ProfileItem?

    var body: some View {
        Form {
            Section {
                ForEach(store.state.profiles) { item in
                    HStack(spacing: 10) {
                        // This profile's name as the sidebar shows it.
                        let name = item.current ? store.state.profile.name : item.name
                        ProfileAvatar(name: name, png: item.avatarPng, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name.isEmpty ? "Profile" : name).lineLimit(1)
                            if item.current {
                                Text("This window’s profile")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if !item.current {
                            Button("Open") { store.command("profile_open", item.path) }
                            RemoveButton(help: "Delete \(item.name)") { deleting = item }
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Add Profile…") { addingProfile = true }
                }
            } header: {
                Header("Profiles")
            }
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
            Section {
                ForEach(Array(store.state.languages.enumerated()), id: \.element.code) { index, language in
                    LabeledContent {
                        HStack(spacing: 10) {
                            Button {
                                store.command("language_move", ["code": language.code, "by": -1])
                            } label: {
                                Image(systemName: "arrow.up")
                            }
                            .buttonStyle(.borderless)
                            .help("Prefer \(language.name) over the language above")
                            .opacity(index == 0 ? 0 : 1)
                            .disabled(index == 0)
                            if store.state.languages.count > 1 {
                                RemoveButton(help: "Remove \(language.name)") {
                                    store.command("language_remove", language.code)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("\(index + 1)")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                            Text(language.name)
                        }
                    }
                }
                Button("Add Language…") { addingLanguage = true }
                ToggleRow(
                    title: "Check spelling while typing",
                    detail: "Uses your Mac’s dictionaries and their languages.",
                    path: \.spellcheck, key: "spellcheck")
            } header: {
                Header("Languages")
            } footer: {
                Footer("Websites in your first language show in it when they can.")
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
        .sheet(isPresented: $addingProfile) {
            RenameProfile(shown: $addingProfile, adding: true)
        }
        .confirmationDialog(
            "Delete this profile?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("Delete \(item.name)", role: .destructive) {
                let reply = store.request("profile_delete", item.path)
                if !reply.ok { NSSound.beep() }
            }
        } message: { item in
            Text("Its windows close, and its history, passwords, bookmarks and settings are erased from this Mac.")
        }
        .sheet(isPresented: $addingLanguage) {
            AddLanguage(shown: $addingLanguage)
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
    }

    private func presentAsked() {
        if store.sheet == "import" {
            store.sheet = nil
            importing = true
        }
        if store.sheet == "add_profile" {
            store.sheet = nil
            addingProfile = true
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

private struct AddLanguage: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool
    @State private var choices: [Snapshot.Language] = []
    @State private var filter = ""
    @State private var picked: String?

    private var shownChoices: [Snapshot.Language] {
        let have = Set(store.state.languages.map(\.code))
        return choices.filter { choice in
            !have.contains(choice.code)
                && (filter.isEmpty || choice.name.localizedCaseInsensitiveContains(filter)
                    || choice.code.localizedCaseInsensitiveContains(filter))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Language")
                .font(.system(size: 15, weight: .bold))
            FilterField(text: $filter, prompt: "Search languages")
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            List(shownChoices, selection: $picked) { choice in
                Text(choice.name).tag(choice.code)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            .frame(height: 260)
            .onDoubleClick { add() }
            HStack {
                Spacer()
                Button("Cancel") { shown = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(picked == nil)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            let reply = store.request("language_choices")
            let list = reply.values["languages"] as? [[String: Any]] ?? []
            choices = list.compactMap { item in
                guard let code = item["code"] as? String, let name = item["name"] as? String
                else { return nil }
                return Snapshot.Language(code: code, name: name)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func add() {
        guard let picked else { return }
        store.command("language_add", picked)
        shown = false
    }
}

private extension View {
    /// Runs `action` on a double click, leaving single clicks to the view.
    func onDoubleClick(_ action: @escaping () -> Void) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded(action))
    }
}
