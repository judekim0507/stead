// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct SystemPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section(header: Header("Performance")) {
                ToggleRow(
                    title: "Memory Saver",
                    detail: "Frees memory from tabs you haven’t used in a while. They reload when you come back.",
                    path: \.memorySaver, key: "memory_saver")
                if store.state.memorySaver {
                    Picker(selection: store.binding(\.memorySaverLevel, "memory_saver_level")) {
                        Text("Moderate").tag(0)
                        Text("Balanced").tag(1)
                        Text("Maximum").tag(2)
                    } label: {
                        Labelled(
                            title: "Free memory",
                            detail: "Maximum frees it soonest, so more tabs reload.")
                    }
                }
                Picker(selection: store.binding(\.energySaver, "energy_saver")) {
                    Text("Off").tag(0)
                    Text("When battery is low").tag(1)
                    Text("On battery").tag(2)
                } label: {
                    Labelled(
                        title: "Energy Saver",
                        detail: "Limits animation and background work to make your battery last.")
                }
            }
            Section(header: Header("System")) {
                ToggleRow(
                    title: "Use graphics acceleration",
                    detail: "Turn it off only if pages draw wrongly.",
                    path: \.hardwareAcceleration, key: "hardware_acceleration")
                if store.state.relaunchNeeded {
                    ActionRow(
                        title: "Relaunch to apply",
                        detail: "Your windows and tabs come back.",
                        button: "Relaunch"
                    ) { store.command("relaunch") }
                }
                ToggleRow(
                    title: "Keep running in the background",
                    detail: "Lets extensions and apps keep working after you close every window.",
                    path: \.backgroundApps, key: "background_apps")
                ActionRow(
                    title: "Proxy",
                    detail: "Stead uses your Mac’s network settings.",
                    button: "Open Network Settings…"
                ) { openSystem("x-apple.systempreferences:com.apple.Network-Settings.extension") }
            }
            Section {
                ActionRow(
                    title: "Restore default settings",
                    detail: "Resets your search engine, start pages and site permissions, turns off extensions and signs you out of sites. Bookmarks, history, passwords and pinned tabs stay.",
                    button: "Reset…"
                ) {
                    confirm(
                        "Restore default settings?",
                        "Extensions are turned off and cookies are cleared, so you’ll need to sign in to sites again.",
                        button: "Reset"
                    ) { store.command("reset_settings") }
                }
            } header: {
                Header("Reset")
            } footer: {
                if store.resets > 0 {
                    Footer("Settings are back to their defaults.")
                }
            }
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
    }

    /// chrome://settings/resetProfileSettings asks for the reset straight away.
    private func presentAsked() {
        guard store.sheet == "reset" else { return }
        store.sheet = nil
        DispatchQueue.main.async {
            confirm(
                "Restore default settings?",
                "Extensions are turned off and cookies are cleared, so you’ll need to sign in to sites again.",
                button: "Reset"
            ) { store.command("reset_settings") }
        }
    }
}
