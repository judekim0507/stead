// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppearancePage: View {
    @EnvironmentObject var store: Store

    private static let zooms = [50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300]
    private static let sizes: [(String, Int)] = [
        ("Very Small", 9), ("Small", 12), ("Medium", 16), ("Large", 20), ("Very Large", 24),
    ]
    private static let minimums: [(String, Int)] = [
        ("None", 0), ("9 pt", 9), ("10 pt", 10), ("12 pt", 12), ("14 pt", 14), ("16 pt", 16),
        ("18 pt", 18), ("20 pt", 20), ("24 pt", 24),
    ]
    /// Every family on this Mac, read once.
    fileprivate static let families = NSFontManager.shared.availableFontFamilies

    var body: some View {
        Form {
            Section(header: Header("Pages")) {
                Picker(selection: store.binding(\.colorScheme, "color_scheme")) {
                    Text("Match your Mac").tag(0)
                    Text("Light").tag(1)
                    Text("Dark").tag(2)
                } label: {
                    Labelled(title: "Look", detail: "For new tabs, and sites that have both a light and a dark design.")
                }
                Picker(selection: store.binding(\.zoom, "zoom")) {
                    ForEach(Self.zooms, id: \.self) { Text("\($0)%").tag($0) }
                    if !Self.zooms.contains(store.state.zoom) {
                        Text("\(store.state.zoom)%").tag(store.state.zoom)
                    }
                } label: {
                    Labelled(title: "Page zoom", detail: "Sites you’ve zoomed keep their own zoom.")
                }
                Picker(selection: store.binding(\.fontSize, "font_size")) {
                    ForEach(Self.sizes, id: \.1) { Text($0.0).tag($0.1) }
                    if !Self.sizes.contains(where: { $0.1 == store.state.fontSize }) {
                        Text("\(store.state.fontSize) pt").tag(store.state.fontSize)
                    }
                } label: {
                    Labelled(title: "Text size")
                }
                Picker(selection: store.binding(\.minimumFontSize, "minimum_font_size")) {
                    ForEach(Self.minimums, id: \.1) { Text($0.0).tag($0.1) }
                    if !Self.minimums.contains(where: { $0.1 == store.state.minimumFontSize }) {
                        Text("\(store.state.minimumFontSize) pt").tag(store.state.minimumFontSize)
                    }
                } label: {
                    Labelled(title: "Smallest text", detail: "Text never gets smaller than this.")
                }
            }
            if !store.state.zoomSites.isEmpty {
                Section(header: Header("Zoomed Sites")) {
                    ForEach(store.state.zoomSites) { site in
                        LabeledContent {
                            HStack(spacing: 10) {
                                Text("\(site.zoom)%")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                RemoveButton(help: "Use the default zoom on \(site.host)") {
                                    store.request("zoom_site_remove", site.host)
                                }
                            }
                        } label: {
                            Text(site.host)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
            Section {
                ToggleRow(
                    title: "Show shortcuts",
                    detail: "Tiles for sites under the search box.",
                    path: \.ntpShortcuts, key: "ntp_shortcuts")
                Picker(selection: store.binding(\.ntpOwnShortcuts, "ntp_own_shortcuts")) {
                    Text("Sites you visit most").tag(false)
                    Text("Ones you add").tag(true)
                } label: {
                    Labelled(title: "Shortcuts")
                }
                .disabled(!store.state.ntpShortcuts)
                if store.state.ntpBackgroundAllowed {
                    LabeledContent {
                        HStack(spacing: 8) {
                            if store.state.ntpBackground {
                                Button("Remove") { store.command("ntp_background_remove") }
                            }
                            Button("Choose…") { chooseBackground() }
                        }
                    } label: {
                        Labelled(
                            title: "Background",
                            detail: store.state.ntpBackground ? "A picture of yours." : "None.")
                    }
                }
            } header: {
                Header("New Tab")
            }
            Section {
                FontRow(title: "Standard", path: \.fontStandard, key: "font_standard")
                FontRow(title: "Serif", path: \.fontSerif, key: "font_serif")
                FontRow(title: "Sans-serif", path: \.fontSans, key: "font_sans")
                FontRow(title: "Monospace", path: \.fontFixed, key: "font_fixed")
            } header: {
                Header("Fonts")
            } footer: {
                Footer("Used when a page doesn’t choose its own fonts.")
            }
            Section {
                ToggleRow(
                    title: "Highlight what has focus",
                    detail: "Briefly rings the link or field you move to.",
                    path: \.focusHighlight, key: "focus_highlight")
                ToggleRow(
                    title: "Move through pages with a text cursor",
                    detail: "Select text with the keyboard. Press F7 to switch it on or off.",
                    path: \.caretBrowsing, key: "caret_browsing")
                ToggleRow(
                    title: "Press Tab to move through links",
                    detail: "Tab stops on links as well as fields. Option-Tab does the other.",
                    path: \.tabsToLinks, key: "tabs_to_links")
                ActionRow(
                    title: "Captions",
                    detail: "Videos show captions in the style you pick for your Mac.",
                    button: "Open…"
                ) { openSystem("x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Captioning") }
                ActionRow(
                    title: "More accessibility settings",
                    detail: "Zoom, contrast and VoiceOver work in Stead as in every Mac app.",
                    button: "Open…"
                ) { openSystem("x-apple.systempreferences:com.apple.Accessibility-Settings.extension") }
            } header: {
                Header("Accessibility")
            }
        }
    }
}

extension AppearancePage {
    fileprivate func chooseBackground() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Choose"
        panel.message = "Choose a picture for new tabs."
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            store.command("ntp_background_choose", url.path)
        }
        if let window = SettingsWindow.shared.current {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}

private struct FontRow: View {
    @EnvironmentObject var store: Store
    let title: String
    let path: WritableKeyPath<Snapshot, String>
    let key: String

    var body: some View {
        let current = store.state[keyPath: path]
        Picker(selection: store.binding(path, key)) {
            Text("Default").tag("")
            Divider()
            if !current.isEmpty && !AppearancePage.families.contains(current) {
                Text(current).tag(current)
            }
            ForEach(AppearancePage.families, id: \.self) { family in
                Text(family).tag(family)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                if !current.isEmpty {
                    Text("Aa")
                        .font(.custom(current, size: 13))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
