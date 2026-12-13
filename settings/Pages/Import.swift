// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Where an import comes from.
private enum Source: Hashable {
    /// Chrome, Arc, Brave...: read here, then handed to Stead.
    case chromium(ChromiumBrowser)
    /// Firefox or Safari, through Chromium's importer.
    case builtin(Snapshot.ImportSource)
    /// An exported bookmarks .html file.
    case file

    var name: String {
        switch self {
        case .chromium(let browser): browser.name
        case .builtin(let source): source.name
        case .file: "Bookmarks File"
        }
    }

    /// What can come over, in the order shown.
    var items: [String] {
        switch self {
        case .chromium: ["bookmarks", "history"]
        case .builtin(let source):
            ["bookmarks", "history", "passwords", "search", "autofill"]
                .filter(source.items.contains)
        case .file: ["bookmarks"]
        }
    }
}

private let itemTitles = [
    "bookmarks": "Bookmarks", "history": "History", "passwords": "Passwords",
    "search": "Search engines", "autofill": "Form entries",
]

/// Brings bookmarks and history over from another browser.
struct ImportSheet: View {
    @EnvironmentObject var store: Store
    @Binding var shown: Bool

    @State private var chromium = ChromiumBrowser.installed()
    @State private var source: Source?
    @State private var profiles: [ChromiumProfile] = []
    @State private var profile: ChromiumProfile?
    @State private var reading = false
    @State private var chosen: Set<String> = ["bookmarks", "history"]
    @State private var working = false
    @State private var error: String?
    /// macOS refused to let Stead read the browser's data.
    @State private var needsAccess = false
    @State private var done: String?

    private var sources: [Source] {
        chromium.map(Source.chromium) + store.state.importSources.map(Source.builtin)
            + [.file]
    }

    var body: some View {
        Group {
            if let done {
                finished(done)
            } else {
                form
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            store.command("import_detect")
            if source == nil { pick(sources.first) }
        }
        .onChange(of: store.imported) { _, result in
            guard working, let result else { return }
            working = false
            if result {
                done = "Your \(source?.name ?? "browser") data is in Stead."
            } else {
                if case .builtin(let item) = source {
                    error = "Stead couldn’t import from \(item.name). If it’s open, quit it and try again."
                } else {
                    error = "Stead couldn’t import that file."
                }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import Browser Data")
                    .font(.system(size: 15, weight: .bold))
                Text("Bring your bookmarks and history over. Nothing changes in the other browser.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("From").gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                    Picker("From", selection: Binding(get: { source }, set: pick)) {
                        ForEach(sources, id: \.self) { item in
                            Label {
                                Text(item.name)
                            } icon: {
                                icon(item)
                            }
                            .tag(Optional(item))
                        }
                    }
                    .labelsHidden()
                    .disabled(working)
                }
                if profiles.count > 1 {
                    GridRow {
                        Text("Profile").foregroundStyle(.secondary)
                        Picker("Profile", selection: $profile) {
                            ForEach(profiles) { item in
                                Text(item.name).tag(Optional(item))
                            }
                        }
                        .labelsHidden()
                        .disabled(working)
                    }
                }
                if let source, source != .file {
                    GridRow(alignment: .top) {
                        Text("Import").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(source.items, id: \.self) { item in
                                Toggle(itemTitles[item] ?? item, isOn: Binding(
                                    get: { chosen.contains(item) },
                                    set: { on in
                                        if on { chosen.insert(item) } else { chosen.remove(item) }
                                    }))
                                .toggleStyle(.checkbox)
                            }
                        }
                        .disabled(working)
                    }
                }
            }

            if source == .file {
                Text("Choose an HTML file exported from another browser’s bookmarks.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if let error {
                Label(error, systemImage: needsAccess ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(needsAccess ? Color.secondary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                if needsAccess {
                    Button("Open Full Disk Access Settings") {
                        openSystem("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                    }
                }
            }

            HStack {
                if working || reading {
                    ProgressView().controlSize(.small)
                    Text(working ? "Importing…" : "Reading…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { shown = false }
                    .keyboardShortcut(.cancelAction)
                    .disabled(working)
                Button(source == .file ? "Choose File…" : "Import", action: start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canStart)
            }
        }
    }

    private func finished(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.green)
            Text("Imported")
                .font(.system(size: 15, weight: .bold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { shown = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private func icon(_ source: Source) -> some View {
        switch source {
        case .chromium(let browser):
            if let image = browser.icon {
                Image(nsImage: resized(image))
            } else {
                Image(systemName: "globe")
            }
        case .builtin(let source):
            let bundle = source.name.contains("Safari") ? "com.apple.Safari" : "org.mozilla.firefox"
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                Image(nsImage: resized(NSWorkspace.shared.icon(forFile: url.path)))
            } else {
                Image(systemName: "globe")
            }
        case .file:
            Image(systemName: "doc")
        }
    }

    private func resized(_ image: NSImage) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    private var canStart: Bool {
        guard let source, !working, !reading, !store.state.importing else { return false }
        if source == .file { return true }
        if case .chromium = source, profile == nil { return false }
        return !chosen.isDisjoint(with: source.items)
    }

    private func pick(_ next: Source?) {
        source = next
        error = nil
        needsAccess = false
        profiles = []
        profile = nil
        guard case .chromium(let browser) = next else { return }
        reading = true
        Task.detached {
            let result = Result { try ChromiumReader.profiles(browser) }
            await MainActor.run {
                guard source == next else { return }
                reading = false
                switch result {
                case .success(let found):
                    profiles = found
                    profile = found.first
                case .failure(let failure):
                    fail(failure)
                }
            }
        }
    }

    private func fail(_ failure: Error) {
        if case ImportError.protected = failure { needsAccess = true }
        error = failure.localizedDescription
    }

    private func start() {
        guard let source else { return }
        error = nil
        switch source {
        case .chromium(let browser):
            guard let profile else { return }
            importChromium(browser, profile)
        case .builtin(let item):
            store.imported = nil
            let reply = store.request("import_start", [
                "index": item.index,
                "items": source.items.filter(chosen.contains),
            ])
            if reply.ok { working = true } else { error = reply.error }
        case .file:
            chooseFile()
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html]
        panel.prompt = "Import"
        let picked: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            store.imported = nil
            let reply = store.request("import_file", url.path)
            if reply.ok { working = true } else { error = reply.error }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: picked)
        } else {
            picked(panel.runModal())
        }
    }

    private func importChromium(_ browser: ChromiumBrowser, _ profile: ChromiumProfile) {
        let wantBookmarks = chosen.contains("bookmarks")
        let wantHistory = chosen.contains("history")
        working = true
        Task.detached {
            let read = Result { () throws -> ([[String: Any]], [[String: Any]]) in
                (wantBookmarks ? try ChromiumReader.bookmarks(browser, profile) : [],
                 wantHistory ? try ChromiumReader.history(browser, profile) : [])
            }
            await MainActor.run {
                switch read {
                case .failure(let failure):
                    working = false
                    fail(failure)
                case .success(let (bookmarks, pages)):
                    finishChromium(browser, bookmarks: bookmarks, pages: pages)
                }
            }
        }
    }

    private func finishChromium(
        _ browser: ChromiumBrowser, bookmarks: [[String: Any]], pages: [[String: Any]]
    ) {
        var marks = 0
        var visited = 0
        if !bookmarks.isEmpty {
            let reply = store.request("import_bookmarks", ["from": browser.name, "bookmarks": bookmarks])
            guard reply.ok else {
                working = false
                error = reply.error
                return
            }
            marks = reply.values["count"] as? Int ?? 0
        }
        for start in stride(from: 0, to: pages.count, by: 2_000) {
            let batch = Array(pages[start..<min(start + 2_000, pages.count)])
            let reply = store.request("import_history", ["pages": batch])
            visited += reply.values["count"] as? Int ?? 0
        }
        working = false
        if marks == 0 && visited == 0 {
            error = ImportError.empty(browser.name).localizedDescription
            return
        }
        let parts = [
            marks > 0 ? "\(marks.formatted()) bookmark\(marks == 1 ? "" : "s")" : nil,
            visited > 0 ? "\(visited.formatted()) page\(visited == 1 ? "" : "s") of history" : nil,
        ].compactMap { $0 }
        done = "Stead brought over \(parts.joined(separator: " and ")) from \(browser.name)."
    }
}
