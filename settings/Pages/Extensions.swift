// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct ExtensionsPage: View {
    @EnvironmentObject var store: Store
    @State private var detail: String?
    @State private var shortcuts = false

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
                LabeledContent {
                    Button(store.state.extensionsUpdating ? "Checking…" : "Update Now") {
                        store.command("extensions_update")
                    }
                    .disabled(store.state.extensionsUpdating)
                } label: {
                    Labelled(
                        title: "Updates",
                        detail: store.extensionsChecked != nil && !store.state.extensionsUpdating
                            ? "Up to date. Stead also checks every few hours."
                            : "Stead checks every few hours. Update Now installs what’s new at once.")
                }
                ActionRow(
                    title: "Keyboard shortcuts",
                    detail: "Keys that open or run an extension.",
                    button: "Edit…"
                ) { shortcuts = true }
            }
            Section {
                Picker(selection: store.flagChoice("extension-mime-request-handling")) {
                    Text("Don’t install them").tag(0)
                    Text("Ask to install them").tag(2)
                    Text("Download them as files").tag(1)
                } label: {
                    Labelled(
                        title: "Extensions from other sites",
                        detail: "What happens when a site other than the Chrome Web Store offers an extension.")
                }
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
        .sheet(isPresented: $shortcuts) {
            ShortcutsSheet { shortcuts = false }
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
        if id == "shortcuts" {
            shortcuts = true
            return
        }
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
                            if !item.errors.isEmpty {
                                Label("\(item.errors.count)", systemImage: "exclamationmark.triangle.fill")
                                    .labelStyle(.titleAndIcon)
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(item.errors.contains { $0.level == "error" } ? .red : .orange)
                                    .help(item.errors.count == 1 ? "1 error" : "\(item.errors.count) errors")
                            }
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
                    if !item.commands.isEmpty {
                        Section {
                            ForEach(item.commands, id: \.name) { command in
                                ShortcutRow(id: id, command: command)
                            }
                        } header: {
                            Header("Keyboard Shortcuts")
                        }
                    }
                    if !item.errors.isEmpty {
                        Section {
                            ForEach(item.errors, id: \.id) { error in
                                ErrorRow(id: id, error: error)
                            }
                        } header: {
                            HStack {
                                Header("Errors")
                                Spacer()
                                Button("Clear All") {
                                    store.command("extension_errors_clear", ["id": id])
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11))
                            }
                        }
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

/// Every extension's keyboard shortcuts at once, as
/// chrome://extensions/shortcuts lists them.
private struct ShortcutsSheet: View {
    @EnvironmentObject var store: Store
    let close: () -> Void

    private var extensions: [Snapshot.Extension] {
        store.state.extensions.filter { $0.enabled && !$0.commands.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Keyboard Shortcuts").font(.system(size: 15, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            Form {
                if extensions.isEmpty {
                    Text("No extensions have shortcuts.")
                        .foregroundStyle(.secondary)
                }
                ForEach(extensions) { item in
                    Section {
                        ForEach(item.commands, id: \.name) { command in
                            ShortcutRow(id: item.id, command: command)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            ExtensionIcon(path: item.icon, size: 16)
                            Header(item.name)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text("Click a shortcut, then press the keys.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 460, height: 470)
    }
}

/// One command: what it does, its keys, and whether they work outside Stead.
private struct ShortcutRow: View {
    @EnvironmentObject var store: Store
    let id: String
    let command: Snapshot.ExtensionCommand

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if !command.shortcut.isEmpty {
                    Picker("", selection: Binding(
                        get: { command.global },
                        set: { store.request("extension_shortcut", ["id": id, "name": command.name, "global": $0]) }
                    )) {
                        Text("In Stead").tag(false)
                        Text("Everywhere").tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Everywhere works even when Stead isn’t in front.")
                }
                ShortcutRecorder(shortcut: command.shortcut) { keys in
                    store.request("extension_shortcut", ["id": id, "name": command.name, "keys": keys]).ok
                }
            }
        } label: {
            Text(command.description.isEmpty ? command.name : command.description)
                .lineLimit(2)
        }
    }
}

/// Click, then press keys: records a shortcut as Chromium spells it, like
/// "Command+Shift+Y". Escape cancels; Delete clears it.
private struct ShortcutRecorder: View {
    let shortcut: String
    /// Sends the keys, or "" to clear; false if Stead refused them.
    let save: (String) -> Bool
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Text(recording ? "Type a shortcut" : shortcut.isEmpty ? "Not set" : shortcut)
                    .font(.system(size: 12, weight: shortcut.isEmpty || recording ? .regular : .medium))
                    .foregroundStyle(recording || shortcut.isEmpty ? .secondary : .primary)
                    .frame(minWidth: 96)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.quaternary.opacity(recording ? 0.3 : 0.6)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(recording ? Color.accentColor : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shortcut.isEmpty ? "Set shortcut" : "Shortcut \(shortcut)")
            if !shortcut.isEmpty && !recording {
                RemoveButton(help: "Clear shortcut") { _ = save("") }
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() {
        recording ? stop() : start()
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53 {  // Escape
                stop()
            } else if (event.keyCode == 51 || event.keyCode == 117),
                      modifiers.isDisjoint(with: [.command, .control, .option]) {
                _ = save("")
                stop()
            } else if let keys = Self.keys(event), save(keys) {
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Chromium's spelling, or nil without ⌘, ⌃ or ⌥ or on a key it can't use.
    static func keys(_ event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var parts: [String] = []
        if flags.contains(.command) { parts.append("Command") }
        if flags.contains(.control) { parts.append("Ctrl") }
        if flags.contains(.option) { parts.append("Alt") }
        guard !parts.isEmpty else { return nil }
        if flags.contains(.shift) { parts.append("Shift") }
        let named: [UInt16: String] = [
            123: "Left", 124: "Right", 125: "Down", 126: "Up",
            115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
            117: "Delete", 114: "Insert", 49: "Space", 43: "Comma", 47: "Period",
        ]
        if let name = named[event.keyCode] {
            parts.append(name)
        } else if let char = event.characters(byApplyingModifiers: [])?.uppercased(),
                  char.count == 1, let scalar = char.unicodeScalars.first,
                  CharacterSet.uppercaseLetters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar),
                  scalar.isASCII {
            parts.append(char)
        } else {
            return nil
        }
        return parts.joined(separator: "+")
    }
}

/// One error the extension hit: what it said and where, with the calls that
/// led there a click away.
private struct ErrorRow: View {
    @EnvironmentObject var store: Store
    let id: String
    let error: Snapshot.ExtensionError
    @State private var expanded = false

    private var symbol: (String, Color) {
        switch error.level {
        case "error": ("xmark.octagon.fill", .red)
        case "warning": ("exclamationmark.triangle.fill", .orange)
        default: ("info.circle.fill", .secondary)
        }
    }

    /// "background.js:12", or the manifest for its problems.
    private var place: String {
        if let top = error.stack.first, !top.source.isEmpty {
            return "\(Self.file(top.source)):\(top.line)"
        }
        return Self.file(error.source)
    }

    static func file(_ source: String) -> String {
        guard let url = URL(string: source), url.scheme != nil else { return source }
        let path = url.path
        return path.isEmpty || path == "/" ? source : String(path.drop(while: { $0 == "/" }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol.0)
                    .foregroundStyle(symbol.1)
                    .font(.system(size: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(error.message)
                        .font(.system(size: 12))
                        .lineLimit(expanded ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    HStack(spacing: 6) {
                        Text(place)
                            .font(.system(size: 11).monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if error.count > 1 {
                            Text("×\(error.count)")
                                .font(.system(size: 11).monospacedDigit())
                        }
                    }
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
                if !error.stack.isEmpty {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? "Hide the calls" : "Show the calls that led here")
                    .accessibilityLabel(expanded ? "Hide stack trace" : "Show stack trace")
                }
                RemoveButton(help: "Clear this error") {
                    store.command("extension_errors_clear", ["id": id, "error": error.id])
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(error.stack.enumerated()), id: \.offset) { _, frame in
                        HStack(spacing: 6) {
                            Text(frame.function.isEmpty ? "(anonymous)" : frame.function)
                                .foregroundStyle(.secondary)
                            Text("\(Self.file(frame.source)):\(frame.line):\(frame.column)")
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .font(.system(size: 11).monospaced())
                .textSelection(.enabled)
                .padding(.leading, 22)
            }
        }
        .padding(.vertical, 2)
    }
}
