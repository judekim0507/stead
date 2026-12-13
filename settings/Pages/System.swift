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
        }
    }
}
