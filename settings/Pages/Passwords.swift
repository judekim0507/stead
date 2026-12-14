// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

struct PasswordsPage: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var open: Snapshot.Password?
    @State private var adding = false
    /// Shows only the passwords with this checkup issue.
    @State private var issue: String?

    private var shown: [Snapshot.Password] {
        let all = store.state.passwords.sorted {
            ($0.site.lowercased(), $0.username.lowercased())
                < ($1.site.lowercased(), $1.username.lowercased())
        }.filter { issue == nil || $0.issues.contains(issue!) }
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        if words.isEmpty { return all }
        return all.filter {
            $0.site.lowercased().contains(words) || $0.username.lowercased().contains(words)
                || $0.url.lowercased().contains(words)
        }
    }

    var body: some View {
        Form {
            if store.state.passwordsReady && !store.state.passwords.isEmpty {
                Checkup(passwords: store.state.passwords, issue: $issue)
            }
            Section {
                if issue != nil {
                    LabeledContent {
                        Button("Show All") { issue = nil }
                    } label: {
                        Text(Issue.title(issue ?? "", count: shown.count))
                            .foregroundStyle(.secondary)
                    }
                }
                if !store.state.passwordsReady {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading passwords…").foregroundStyle(.secondary)
                    }
                } else if store.state.passwords.isEmpty {
                    Text("No saved passwords yet.").foregroundStyle(.secondary)
                } else {
                    if store.state.passwords.count > 6 {
                        FilterField(text: $query, prompt: "Search passwords")
                    }
                    ForEach(shown) { password in
                        PasswordRow(password: password) { open = password }
                    }
                    if shown.isEmpty {
                        Text("No passwords match “\(query)”.").foregroundStyle(.secondary)
                    }
                }
                if issue == nil {
                    Button("Add Password…") { adding = true }
                        .disabled(!store.state.passwordsReady)
                }
            } header: {
                Header(issue == nil ? "Saved Passwords" : "Passwords to Change")
            } footer: {
                Footer("Stead asks for Touch ID or your Mac’s password before it shows one.")
            }
            Section(header: Header("Move Passwords")) {
                ActionRow(
                    title: "Import passwords",
                    detail: "From a CSV file, as Chrome, Safari and password managers export them.",
                    button: "Import…"
                ) { importPasswords() }
                .disabled(!store.state.passwordsReady)
                ActionRow(
                    title: "Export passwords",
                    detail: "To a CSV file other browsers can import. Anyone who opens it can read them.",
                    button: "Export…"
                ) { exportPasswords() }
                .disabled(!store.state.passwordsReady || store.state.passwords.isEmpty)
            }
            Section(header: Header("Options")) {
                ToggleRow(title: "Offer to save passwords", path: \.savePasswords, key: "save_passwords")
                ToggleRow(
                    title: "Sign in automatically",
                    detail: "Use saved passwords to sign in to sites without asking.",
                    path: \.autosignin, key: "autosignin")
                ActionRow(
                    title: "Passkeys",
                    detail: "Sites sign you in with the passkeys in your Mac’s Passwords app, or a security key.",
                    button: "Open Passwords…"
                ) { openSystem("com.apple.Passwords") }
            }
            if !store.state.neverSaved.isEmpty {
                Section {
                    ForEach(store.state.neverSaved) { site in
                        HStack {
                            Text(site.site)
                            Spacer()
                            RemoveButton(help: "Offer to save on this site again") {
                                store.command("never_saved_remove", ["id": site.id])
                            }
                        }
                    }
                } header: {
                    Header("Never Saved")
                } footer: {
                    Footer("You asked Stead never to offer to save passwords on these sites.")
                }
            }
        }
        .onChange(of: store.state.passwords) { _, passwords in
            // Once every one of them is fixed, the whole list comes back.
            if let issue, !passwords.contains(where: { $0.issues.contains(issue) }) {
                self.issue = nil
            }
        }
        .onAppear(perform: presentAsked)
        .onChange(of: store.sheet) { _, _ in presentAsked() }
        .sheet(item: $open) { password in
            PasswordDetail(password: password) { open = nil }
        }
        .sheet(isPresented: $adding) {
            PasswordEditor(original: nil, secret: nil) { adding = false }
        }
        .onChange(of: store.passwordsMessage) { _, message in
            guard let message else { return }
            store.passwordsMessage = nil
            let alert = NSAlert()
            alert.messageText = message.title
            alert.informativeText = message.detail
            if let window = SettingsWindow.shared.current {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }

    private func importPasswords() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.prompt = "Import"
        panel.message = "Choose a CSV of passwords."
        present(panel) { url in
            let reply = store.request("passwords_import", url.path)
            if !reply.ok {
                store.passwordsMessage = .init(title: "Passwords weren’t imported", detail: reply.error ?? "")
            }
        }
    }

    private func exportPasswords() {
        Vault.unlock("export your passwords") {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.commaSeparatedText]
            panel.nameFieldStringValue = "Stead Passwords.csv"
            panel.prompt = "Export"
            present(panel) { url in
                let reply = store.request("passwords_export", url.path)
                if !reply.ok {
                    store.passwordsMessage = .init(title: "Passwords weren’t exported", detail: reply.error ?? "")
                }
            }
        }
    }

    private func present(_ panel: NSSavePanel, then done: @escaping (URL) -> Void) {
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            done(url)
        }
        if let window = SettingsWindow.shared.current {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }

    /// A search result asked for one password ("password:<id>").
    private func presentAsked() {
        guard let target = store.sheet, target.hasPrefix("password:") else { return }
        store.sheet = nil
        let id = String(target.dropFirst(9))
        open = store.state.passwords.first { $0.id == id }
    }
}

// MARK: - Unlocking

/// Proves it's the Mac's owner before a password shows: Touch ID, or the
/// login password. One success holds for a few minutes, as in Chrome.
@MainActor
enum Vault {
    private static var until = Date.distantPast

    static func unlock(_ reason: String, then action: @escaping () -> Void) {
        if Date() < until {
            action()
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // A Mac with no password set has nothing to ask.
            action()
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async {
                guard ok else { return }
                until = Date().addingTimeInterval(5 * 60)
                action()
            }
        }
    }

    static func lock() { until = .distantPast }
}

/// Copies text that clipboard managers should leave out of their history.
@MainActor
func copySecret(_ text: String) {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(text, forType: .string)
    board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
}

// MARK: - Rows

struct Monogram: View {
    let site: String
    var size: CGFloat = 26

    var body: some View {
        let name = Self.name(site)
        let letter = name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "•"
        let hue = Double(name.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(hue: hue, saturation: 0.45, brightness: 0.62),
                        Color(hue: hue, saturation: 0.55, brightness: 0.42),
                    ],
                    startPoint: .top, endPoint: .bottom)
            )
            .overlay(
                Text(letter)
                    .font(.system(size: size * 0.48, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white))
            .frame(width: size, height: size)
    }

    /// The part people know a site by: www.bing.com and search.brave.com
    /// are B.
    private static func name(_ site: String) -> Substring {
        let lower = Substring(site.lowercased())
        for prefix in ["www.", "m.", "search.", "accounts.", "login."] where lower.hasPrefix(prefix) {
            return lower.dropFirst(prefix.count)
        }
        return lower
    }
}

/// The checkup's words for each issue.
enum Issue {
    static let order = ["leaked", "reused", "weak"]

    static func tag(_ issue: String) -> String {
        switch issue {
        case "leaked": "Leaked"
        case "reused": "Reused"
        default: "Weak"
        }
    }

    static func title(_ issue: String, count: Int) -> String {
        let one = count == 1
        switch issue {
        case "leaked": return one ? "1 leaked password" : "\(count) leaked passwords"
        case "reused": return one ? "1 reused password" : "\(count) reused passwords"
        default: return one ? "1 weak password" : "\(count) weak passwords"
        }
    }

    static func detail(_ issue: String) -> String {
        switch issue {
        case "leaked": "A data breach exposed these. Change them now."
        case "reused": "Used on more than one site, so one leak opens the others."
        default: "Short or common enough to guess."
        }
    }

    static func advice(_ issue: String) -> String {
        switch issue {
        case "leaked": "A data breach exposed this password. Change it on the site now."
        case "reused": "You use this password on another site too. Give each site its own."
        default: "This password is easy to guess. Change it on the site to a stronger one."
        }
    }
}

/// Weak and reused passwords, found on this Mac without sending them anywhere.
private struct Checkup: View {
    let passwords: [Snapshot.Password]
    @Binding var issue: String?

    var body: some View {
        let counts = Issue.order.map { kind in
            (kind, passwords.filter { $0.issues.contains(kind) }.count)
        }.filter { $0.1 > 0 }
        Section {
            if counts.isEmpty {
                LabeledContent {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } label: {
                    Labelled(
                        title: "No weak or reused passwords",
                        detail: "Stead checks them on your Mac. They never leave it.")
                }
            }
            ForEach(counts, id: \.0) { kind, count in
                LabeledContent {
                    Button(issue == kind ? "Showing" : "Show") { issue = kind }
                        .disabled(issue == kind)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(kind == "leaked" ? .red : .orange)
                        Labelled(title: Issue.title(kind, count: count), detail: Issue.detail(kind))
                    }
                }
            }
        } header: {
            Header("Checkup")
        }
    }
}

private struct PasswordRow: View {
    let password: Snapshot.Password
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Monogram(site: password.site)
                VStack(alignment: .leading, spacing: 1) {
                    Text(password.site).lineLimit(1)
                    Text(password.username.isEmpty ? "No username" : password.username)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                ForEach(password.issues, id: \.self) { issue in
                    Text(Issue.tag(issue))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(issue == "leaked" ? .red : .orange)
                        .padding(.horizontal, 6)
                        .frame(height: 17)
                        .background(
                            Capsule().fill((issue == "leaked" ? Color.red : .orange).opacity(0.14)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A search field for a long list in a form.
struct FilterField: View {
    @Binding var text: String
    let prompt: String
    /// Takes the keyboard when its page opens, so typing on a list page
    /// like History filters the list rather than searching settings.
    var takesFocus = false
    @FocusState private var focused: Bool
    /// ⌘F, on a page whose field takes the keyboard.
    static let focus = Notification.Name("SteadFilterFieldFocus")

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .labelsHidden()
                .focused($focused)
                // Escape clears the filter, as in the settings search.
                .onKeyPress(.escape) {
                    if text.isEmpty { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FilterField.focus)) { _ in
            if takesFocus { focused = true }
        }
        .onAppear {
            guard takesFocus else { return }
            // After the window has picked its first responder.
            DispatchQueue.main.async { focused = true }
        }
    }
}

// MARK: - Detail

private struct PasswordDetail: View {
    @EnvironmentObject var store: Store
    let password: Snapshot.Password
    let close: () -> Void
    @State private var secret: (password: String, note: String)?
    @State private var editing = false
    @State private var error: String?

    var body: some View {
        if editing, let secret {
            PasswordEditor(original: password, secret: secret) {
                editing = false
                close()
            }
        } else {
            details
        }
    }

    /// Where the site lets you change it: the well-known address most sites
    /// answer, as Safari and Chrome use.
    private var changeURL: String? {
        guard let url = URL(string: password.url), let scheme = url.scheme,
              scheme == "https" || scheme == "http", let host = url.host
        else { return nil }
        return "\(scheme)://\(host)/.well-known/change-password"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Monogram(site: password.site, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(password.site).font(.system(size: 15, weight: .bold))
                    if let url = URL(string: password.url), !password.url.isEmpty {
                        Button(password.url) { store.open(url.absoluteString) }
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            ForEach(password.issues, id: \.self) { issue in
                Label {
                    Text(Issue.advice(issue))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(issue == "leaked" ? .red : .orange)
                }
            }
            if !password.issues.isEmpty, let change = changeURL {
                Button("Change on Site…") {
                    store.open(change)
                    close()
                }
            }
            VStack(spacing: 0) {
                Field(label: "Username") {
                    Text(password.username.isEmpty ? "None" : password.username)
                        .foregroundStyle(password.username.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                } trailing: {
                    if !password.username.isEmpty {
                        IconButton(symbol: "doc.on.doc", help: "Copy username") {
                            copySecret(password.username)
                        }
                    }
                }
                Divider()
                Field(label: "Password") {
                    Text(secret?.password ?? String(repeating: "•", count: 12))
                        .font(.system(size: 13, design: secret == nil ? .default : .monospaced))
                        .textSelection(.enabled)
                } trailing: {
                    IconButton(
                        symbol: secret == nil ? "eye" : "eye.slash",
                        help: secret == nil ? "Show password" : "Hide password"
                    ) {
                        if secret == nil { reveal() } else { secret = nil }
                    }
                    IconButton(symbol: "doc.on.doc", help: "Copy password") {
                        if let secret {
                            copySecret(secret.password)
                        } else {
                            reveal { copySecret($0.password); secret = nil }
                        }
                    }
                }
                if password.hasNote {
                    Divider()
                    Field(label: "Note") {
                        Text(secret?.note ?? "Hidden")
                            .foregroundStyle(secret == nil ? .secondary : .primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } trailing: {
                        EmptyView()
                    }
                }
            }
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
            HStack {
                Button("Delete…", role: .destructive) { remove() }
                Spacer()
                Button("Edit") { reveal { _ in editing = true } }
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func reveal(then action: @escaping ((password: String, note: String)) -> Void = { _ in }) {
        Vault.unlock("show the password for \(password.site)") {
            let reply = store.request("password_reveal", ["id": password.id])
            guard reply.ok else {
                error = reply.error
                return
            }
            let shown = (
                password: reply.values["password"] as? String ?? "",
                note: reply.values["note"] as? String ?? ""
            )
            secret = shown
            action(shown)
        }
    }

    private func remove() {
        confirm(
            "Delete the password for \(password.site)?",
            password.username.isEmpty
                ? "You can’t undo this."
                : "Stead forgets the password for \(password.username). You can’t undo this.",
            button: "Delete"
        ) {
            store.command("password_remove", ["id": password.id])
            close()
        }
    }
}

private struct Field<Value: View, Trailing: View>: View {
    let label: String
    @ViewBuilder let value: () -> Value
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            value()
            Spacer(minLength: 8)
            HStack(spacing: 4) { trailing() }
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        }
        .padding(.vertical, 10)
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

// MARK: - Editor

/// Adds a password (no `original`) or edits one, already unlocked.
private struct PasswordEditor: View {
    @EnvironmentObject var store: Store
    let original: Snapshot.Password?
    let secret: (password: String, note: String)?
    let close: () -> Void
    @State private var site = ""
    @State private var username = ""
    @State private var password = ""
    @State private var note = ""
    @State private var error: String?

    var body: some View {
        SheetForm(
            title: original == nil ? "Add Password" : "Edit Password",
            message: original.map { "For \($0.site)." },
            confirm: "Save", error: error,
            canConfirm: !password.isEmpty && (original != nil || !site.isEmpty),
            cancel: close,
            done: save
        ) {
            if original == nil {
                SheetField(label: "Website", prompt: "example.com", text: $site)
            }
            SheetField(label: "Username", prompt: "Optional", text: $username)
            VStack(alignment: .leading, spacing: 4) {
                Text("Password")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField("Password", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                        .labelsHidden()
                    Button("Suggest") { password = Self.strong() }
                        .help("Fill in a strong password")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Note")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: $note)
                    .font(.system(size: 13))
                    .frame(height: 54)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06)))
            }
        }
        .onAppear {
            username = original?.username ?? ""
            password = secret?.password ?? ""
            note = secret?.note ?? ""
        }
    }

    private func save() {
        var fields: [String: Any] = ["username": username, "password": password, "note": note]
        if let original {
            fields["id"] = original.id
        } else {
            fields["url"] = site.trimmingCharacters(in: .whitespaces)
        }
        let reply = store.request("password_save", fields)
        if reply.ok { close() } else { error = reply.error }
    }

    /// Four groups of letters and digits, as Safari suggests: easy to read
    /// out, hard to guess (about 71 bits).
    static func strong() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var groups: [String] = []
        for _ in 0..<3 {
            var group = ""
            for _ in 0..<4 {
                var byte: UInt8 = 0
                repeat {
                    _ = SecRandomCopyBytes(kSecRandomDefault, 1, &byte)
                } while Int(byte) >= 256 - 256 % alphabet.count
                group.append(alphabet[Int(byte) % alphabet.count])
            }
            groups.append(group)
        }
        return groups.joined(separator: "-")
    }
}
