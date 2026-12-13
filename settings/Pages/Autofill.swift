// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

struct AutofillPage: View {
    @EnvironmentObject var store: Store
    @State private var address: Snapshot.Address?
    @State private var card: Snapshot.Card?
    @State private var addingAddress = false
    @State private var addingCard = false

    var body: some View {
        Form {
            Section {
                ToggleRow(
                    title: "Fill in addresses",
                    detail: "Names, addresses, phone numbers and email.",
                    path: \.autofillAddresses, key: "autofill_addresses")
                ForEach(store.state.addresses) { item in
                    ListRow(
                        symbol: "house.fill",
                        title: item.fields.name.isEmpty ? item.summary : item.fields.name,
                        detail: item.fields.name.isEmpty || item.summary == "Address" ? nil : item.summary
                    ) { address = item }
                }
                Button("Add Address…") { addingAddress = true }
                    .disabled(!store.state.autofillReady || !store.state.autofillAddresses)
            } header: {
                Header("Addresses")
            } footer: {
                if !store.state.autofillAddresses {
                    Footer("Turn on Fill in addresses to add one.")
                }
            }
            Section {
                ToggleRow(
                    title: "Fill in payment methods",
                    path: \.autofillCards, key: "autofill_cards")
                ForEach(store.state.cards) { item in
                    ListRow(
                        symbol: "creditcard.fill",
                        title: item.title,
                        detail: item.expired
                            ? "Expired \(item.expiry)" : "Expires \(item.expiry)",
                        warn: item.expired
                    ) { card = item }
                }
                Button("Add Card…") { addingCard = true }
                    .disabled(!store.state.autofillReady || !store.state.autofillCards)
                Toggle(isOn: Binding(
                    get: { store.state.cardReauth },
                    set: { on in
                        Vault.unlock("change how cards are filled") {
                            store.set("card_reauth", on)
                        }
                    })
                ) {
                    Labelled(
                        title: "Ask for Touch ID before filling a card",
                        detail: "Or your Mac’s password, so no one else at your Mac can pay with it.")
                }
                .disabled(!store.state.autofillCards)
                ToggleRow(
                    title: "Save security codes",
                    detail: "Fills in a card’s CVC too, once you’ve typed it.",
                    path: \.saveCvc, key: "save_cvc")
                    .disabled(!store.state.autofillCards)
                ToggleRow(
                    title: "Let sites check for saved cards",
                    detail: "Checkout pages can show faster ways to pay.",
                    path: \.canMakePayment, key: "can_make_payment")
            } header: {
                Header("Payment Methods")
            } footer: {
                Footer(
                    store.state.autofillCards
                        ? "Stead asks for Touch ID or your Mac’s password before it shows a card number."
                        : "Turn on Fill in payment methods to add a card.")
            }
        }
        .sheet(item: $address) { item in
            AddressEditor(original: item) { address = nil }
        }
        .sheet(isPresented: $addingAddress) {
            AddressEditor(original: nil) { addingAddress = false }
        }
        .sheet(item: $card) { item in
            CardEditor(original: item) { card = nil }
        }
        .sheet(isPresented: $addingCard) {
            CardEditor(original: nil) { addingCard = false }
        }
    }
}

extension Snapshot.Address {
    /// "1 Infinite Loop, Cupertino", or what there is of it.
    var summary: String {
        let street = fields.street.split(separator: "\n").first.map(String.init) ?? ""
        let parts = [street, fields.city].filter { !$0.isEmpty }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return [fields.email, fields.phone].first { !$0.isEmpty } ?? "Address"
    }
}

extension Snapshot.Card {
    static let networks: [String: String] = [
        "visaCC": "Visa", "masterCardCC": "Mastercard", "americanExpressCC": "American Express",
        "discoverCC": "Discover", "dinersCC": "Diners Club", "jcbCC": "JCB",
        "unionPayCC": "UnionPay", "eloCC": "Elo", "mirCC": "Mir", "troyCC": "Troy",
        "verveCC": "Verve",
    ]

    var networkName: String { Self.networks[network] ?? "Card" }
    var title: String {
        "\(nickname.isEmpty ? networkName : nickname) •••• \(lastFour)"
    }
    var expiry: String { String(format: "%02d/%02d", month, year % 100) }
}

private struct ListRow: View {
    let symbol: String
    let title: String
    var detail: String?
    var warn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Tile(symbol: symbol, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(warn ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Addresses

private struct AddressEditor: View {
    @EnvironmentObject var store: Store
    let original: Snapshot.Address?
    let close: () -> Void
    @State private var fields = Snapshot.Address.Fields()
    @State private var error: String?

    /// Every region with a two-letter code, by its name here.
    static let countries: [(code: String, name: String)] = Locale.Region.isoRegions
        .map(\.identifier)
        .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
        .compactMap { code in Locale.current.localizedString(forRegionCode: code).map { (code, $0) } }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "Add Address" : "Edit Address")
                .font(.system(size: 15, weight: .bold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                row("Name", $fields.name)
                row("Company", $fields.company, prompt: "Optional")
                GridRow {
                    label("Street")
                    TextEditor(text: $fields.street)
                        .font(.system(size: 13))
                        .frame(height: 40)
                        .scrollContentBackground(.hidden)
                        .padding(3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.06)))
                }
                row("City", $fields.city)
                GridRow {
                    label("State")
                    HStack(spacing: 8) {
                        TextField("State", text: $fields.state, prompt: Text("State or province"))
                            .labelsHidden()
                        TextField("ZIP", text: $fields.zip, prompt: Text("Postal code"))
                            .labelsHidden()
                            .frame(width: 110)
                    }
                }
                GridRow {
                    label("Country")
                    Picker("Country", selection: $fields.country) {
                        Text("None").tag("")
                        ForEach(Self.countries, id: \.code) { country in
                            Text(country.name).tag(country.code)
                        }
                    }
                    .labelsHidden()
                }
                Divider().gridCellColumns(2)
                row("Phone", $fields.phone)
                row("Email", $fields.email)
            }
            .textFieldStyle(.roundedBorder)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
            HStack {
                if let original {
                    Button("Delete…", role: .destructive) {
                        confirm("Delete this address?", "Stead stops filling it in. You can’t undo this.",
                                button: "Delete") {
                            store.command("address_remove", ["id": original.id])
                            close()
                        }
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isBlank)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            if let original {
                fields = original.fields
            } else {
                fields.country = Locale.current.region?.identifier ?? "US"
            }
        }
    }

    /// Nothing but a country, which every new address starts with.
    private var isBlank: Bool {
        var rest = fields
        rest.country = ""
        return rest == Snapshot.Address.Fields()
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    private func row(_ title: String, _ text: Binding<String>, prompt: String = "") -> some View {
        GridRow {
            label(title)
            TextField(title, text: text, prompt: Text(prompt)).labelsHidden()
        }
    }

    private func save() {
        var value: [String: Any] = [
            "name": fields.name, "company": fields.company, "street": fields.street,
            "city": fields.city, "state": fields.state, "zip": fields.zip,
            "country": fields.country, "phone": fields.phone, "email": fields.email,
        ]
        if let original { value["id"] = original.id }
        let reply = store.request("address_save", value)
        if reply.ok { close() } else { error = reply.error }
    }
}

// MARK: - Cards

private struct CardEditor: View {
    @EnvironmentObject var store: Store
    let original: Snapshot.Card?
    let close: () -> Void
    @State private var name = ""
    @State private var number = ""
    @State private var month = Calendar.current.component(.month, from: Date())
    @State private var year = Calendar.current.component(.year, from: Date()) + 3
    @State private var nickname = ""
    @State private var error: String?

    private var editable: Bool { original?.local ?? true }

    private static let thisYear = Calendar.current.component(.year, from: Date())

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "Add Card" : editable ? "Edit Card" : original!.title)
                .font(.system(size: 15, weight: .bold))
            if !editable {
                Text("This card is stored with your account, so Stead can’t change it.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    label("Number")
                    HStack(spacing: 6) {
                        TextField(
                            "Number", text: $number,
                            prompt: Text(original.map { "•••• \($0.lastFour)" } ?? "1234 5678 9012 3456")
                        )
                        .font(.system(size: 13, design: .monospaced))
                        .labelsHidden()
                        if let original, original.local, number.isEmpty {
                            Button("Show") { reveal(original) }
                        }
                    }
                }
                GridRow {
                    label("Name on card")
                    TextField("Name on card", text: $name).labelsHidden()
                }
                GridRow {
                    label("Expires")
                    HStack(spacing: 8) {
                        Picker("Month", selection: $month) {
                            ForEach(1...12, id: \.self) { m in
                                Text(String(format: "%02d", m)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 72)
                        Picker("Year", selection: $year) {
                            ForEach(yearChoices, id: \.self) { y in
                                Text(String(y)).tag(y)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 90)
                    }
                }
                GridRow {
                    label("Nickname")
                    TextField("Nickname", text: $nickname, prompt: Text("Optional")).labelsHidden()
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(!editable)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
            HStack {
                if let original {
                    Button("Delete…", role: .destructive) {
                        confirm("Delete \(original.title)?", "Stead stops filling it in. You can’t undo this.",
                                button: "Delete") {
                            store.command("card_remove", ["id": original.id])
                            close()
                        }
                    }
                }
                Spacer()
                if editable {
                    Button("Cancel", role: .cancel, action: close)
                        .keyboardShortcut(.cancelAction)
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(original == nil && number.isEmpty)
                } else {
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            guard let original else { return }
            name = original.name
            nickname = original.nickname
            if original.month > 0 { month = original.month }
            if original.year > 0 { year = original.year }
        }
    }

    /// From this year (or the card's, if older) to fifteen years on.
    private var yearChoices: [Int] {
        Array(min(Self.thisYear, year)...(Self.thisYear + 15))
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    private func reveal(_ card: Snapshot.Card) {
        Vault.unlock("show the number of \(card.title)") {
            let reply = store.request("card_reveal", ["id": card.id])
            if reply.ok {
                number = reply.values["number"] as? String ?? ""
            } else {
                error = reply.error
            }
        }
    }

    private func save() {
        var value: [String: Any] = [
            "name": name, "number": number, "month": month, "year": year, "nickname": nickname,
        ]
        if let original { value["id"] = original.id }
        let reply = store.request("card_save", value)
        if reply.ok { close() } else { error = reply.error }
    }
}
