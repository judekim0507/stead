// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct PasswordsPage: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section(header: Header("Passwords")) {
                ToggleRow(title: "Offer to save passwords", path: \.savePasswords, key: "save_passwords")
                ToggleRow(
                    title: "Sign in automatically",
                    detail: "Use saved passwords to sign in to sites without asking.",
                    path: \.autosignin, key: "autosignin")
                ActionRow(title: "Saved passwords", button: "Open…") {
                    store.open("chrome://password-manager/passwords")
                }
            }
            Section(header: Header("Autofill")) {
                ToggleRow(title: "Addresses and more", path: \.autofillAddresses, key: "autofill_addresses")
                ToggleRow(title: "Payment methods", path: \.autofillCards, key: "autofill_cards")
                ActionRow(title: "Saved addresses and cards", button: "Manage…") {
                    store.open("chrome://settings/autofill")
                }
            }
        }
    }
}
