// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct AboutPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                    Text("Stead")
                        .font(.system(size: 20, weight: .bold))
                    Text("Version \(store.state.version)")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("Built on ungoogled-chromium, with its interface in Rust.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            Section {
                ActionRow(title: "Open-source licenses", button: "View…") {
                    store.open("chrome://credits")
                }
                ActionRow(
                    title: "Experiments",
                    detail: "Unfinished Chromium features, for testing. Some break things.",
                    button: "Open…"
                ) { store.open("chrome://flags") }
            }
        }
    }
}
