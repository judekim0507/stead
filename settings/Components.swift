// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// A section's icon: a small glass slab with its glyph.
struct Tile: View {
    let symbol: String
    var size: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [Color(white: 0.43), Color(white: 0.25)],
                    startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.32), .white.opacity(0.04)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 0.75)
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 0.5, y: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// A row's label with a line of explanation under it.
struct Labelled: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A section's title: quieter than the rows it heads.
struct Header: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// A section's note under its rows.
struct Footer: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
    }
}

/// A row with a label and one button.
struct ActionRow: View {
    let title: String
    var detail: String? = nil
    let button: String
    let action: () -> Void

    var body: some View {
        LabeledContent {
            Button(button, action: action)
        } label: {
            Labelled(title: title, detail: detail)
        }
    }
}

/// A toggle row onto one boolean in the snapshot.
struct ToggleRow: View {
    @EnvironmentObject var store: Store
    let title: String
    var detail: String? = nil
    let path: WritableKeyPath<Snapshot, Bool>
    let key: String

    var body: some View {
        Toggle(isOn: store.binding(path, key)) {
            Labelled(title: title, detail: detail)
        }
    }
}

/// A switch for one of ungoogled-chromium's flags, which apply on relaunch.
struct FlagRow: View {
    @EnvironmentObject var store: Store
    let title: String
    var detail: String? = nil
    let flag: String
    var inverted = false

    var body: some View {
        Toggle(isOn: store.flag(flag, inverted: inverted)) {
            Labelled(title: title, detail: detail)
        }
    }
}

/// A trailing button that removes its row.
struct RemoveButton: View {
    var help = "Remove"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .font(.system(size: 14))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A form in a sheet: a title, fields, an error line and Cancel / Done.
struct SheetForm<Fields: View>: View {
    let title: String
    var message: String? = nil
    var confirm = "Done"
    var error: String?
    var canConfirm = true
    let cancel: () -> Void
    let done: () -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                if let message {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            fields()
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirm, action: done)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

/// A labelled text field for a sheet.
struct SheetField: View {
    let label: String
    var prompt = ""
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(label, text: $text, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
        }
    }
}

struct FolderLabel: View {
    let path: String

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 16, height: 16)
            Text(FileManager.default.displayName(atPath: path))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(path)
    }
}

/// Asks before something that can't be undone, as a sheet on Settings.
@MainActor
func confirm(
    _ title: String, _ message: String, button: String, icon: NSImage? = nil,
    then action: @escaping () -> Void
) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    if let icon { alert.icon = icon }
    let confirm = alert.addButton(withTitle: button)
    confirm.hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    let done: (NSApplication.ModalResponse) -> Void = { response in
        if response == .alertFirstButtonReturn { action() }
    }
    if var window = SettingsWindow.shared.current {
        // Over an open sheet, AppKit would queue the alert until it closes.
        while let sheet = window.attachedSheet { window = sheet }
        alert.beginSheetModal(for: window, completionHandler: done)
    } else {
        done(alert.runModal())
    }
}

/// Opens a macOS app or settings pane by URL or bundle identifier.
@MainActor
func openSystem(_ target: String) {
    if let url = URL(string: target), url.scheme != nil {
        NSWorkspace.shared.open(url)
    } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) {
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}
