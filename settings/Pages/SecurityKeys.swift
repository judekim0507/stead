// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// A USB security key's PIN, sign-ins and fingerprints, or resetting it: a
/// short conversation with the key, which Chromium relays step by step.
struct SecurityKeySheet: View {
    @EnvironmentObject var store: Store
    let close: () -> Void

    private enum Task { case pin, reset, signins, fingerprints }
    private enum Step: Equatable {
        case choose
        case touch
        case pin
        case working
        case confirm
        case unlock
        case signins
        case fingerprints
        case enrolling
        case done(String)
        case failed(String)
    }

    @State private var task: Task = .pin
    @State private var step: Step = .choose
    @State private var hasPin = false
    @State private var retries: Int?
    @State private var minLength = 4
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var error: String?
    @State private var signins: [Store.SecurityKeySignin] = []
    @State private var removing: Store.SecurityKeySignin?
    @State private var fingerprints: [Store.SecurityKeyFingerprint] = []
    @State private var maxName = 0
    @State private var renaming: Store.SecurityKeyFingerprint?
    @State private var name = ""
    @State private var removingPrint: Store.SecurityKeyFingerprint?
    @State private var remaining: Int?
    @State private var total: Int?
    @State private var hint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            content
            footer
        }
        .padding(20)
        .frame(width: 400)
        .onChange(of: store.securityKey) { _, event in
            guard let event else { return }
            store.securityKey = nil
            receive(event)
        }
        .onDisappear { store.command("security_key_cancel") }
        .confirmationDialog(
            "Remove this sign-in from your key?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { signin in
            Button("Remove", role: .destructive) {
                let reply = store.request("security_key_delete", signin.id)
                if !reply.ok { error = reply.error }
            }
        } message: { signin in
            Text("You won’t be able to sign in to \(signin.site) with this key anymore.")
        }
        .confirmationDialog(
            "Remove this fingerprint from your key?",
            isPresented: Binding(get: { removingPrint != nil }, set: { if !$0 { removingPrint = nil } }),
            presenting: removingPrint
        ) { print in
            Button("Remove", role: .destructive) {
                let reply = store.request("security_key_fingerprint_delete", print.id)
                if reply.ok { step = .working } else { error = reply.error }
            }
        } message: { print in
            Text("“\(print.name)” won’t unlock the key anymore.")
        }
        .alert(
            "Name This Fingerprint",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
            presenting: renaming
        ) { print in
            TextField("Name", text: $name)
            Button("Save") {
                let trimmed = String(name.trimmingCharacters(in: .whitespaces).prefix(maxName > 0 ? maxName : 64))
                guard !trimmed.isEmpty, trimmed != print.name else { return }
                let reply = store.request(
                    "security_key_fingerprint_rename", ["id": print.id, "name": trimmed])
                if reply.ok { step = .working } else { error = reply.error }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("A name helps you tell your fingerprints apart, like “Right thumb”.")
        }
    }

    private var title: String {
        switch step {
        case .choose: "Security Keys"
        case .enrolling: "Add a Fingerprint"
        case .unlock, .signins, .fingerprints:
            task == .fingerprints ? "Fingerprints on Your Key" : "Sign-ins on Your Key"
        case .done: task == .pin ? "PIN Set" : "Key Reset"
        case .failed:
            switch task {
            case .pin: "PIN Not Set"
            case .signins: "Sign-ins Unavailable"
            case .fingerprints: "Fingerprints Unavailable"
            case .reset: "Key Not Reset"
            }
        default:
            task == .fingerprints ? "Fingerprints on Your Key"
                : task == .signins ? "Sign-ins on Your Key"
                : task == .reset ? "Reset Security Key"
                : step == .pin && hasPin ? "Change PIN" : step == .pin ? "Create a PIN" : "Security Key PIN"
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Tile(symbol: "key.horizontal.fill", size: 36)
            Text(title).font(.system(size: 15, weight: .bold))
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .choose:
            VStack(spacing: 8) {
                Choice(
                    symbol: "lock.fill", title: "Set or change the PIN",
                    detail: "Sites can ask for it when you sign in with the key."
                ) { start(.pin) }
                Choice(
                    symbol: "person.badge.key.fill", title: "See its sign-ins",
                    detail: "The passkeys stored on the key, and removing them."
                ) { start(.signins) }
                Choice(
                    symbol: "touchid", title: "Manage fingerprints",
                    detail: "For keys with a sensor: add, name and remove them."
                ) { start(.fingerprints) }
                Choice(
                    symbol: "arrow.counterclockwise", title: "Reset the key",
                    detail: "Erases its PIN and every sign-in on it."
                ) { start(.reset) }
            }
        case .touch, .working, .confirm:
            HStack(alignment: .top, spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 4) {
                    Text(waitingTitle).fixedSize(horizontal: false, vertical: true)
                    if let detail = waitingDetail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, 6)
        case .unlock:
            VStack(alignment: .leading, spacing: 10) {
                PINField(label: "PIN", text: $current)
                Text(retries.map { $0 == 1 ? "1 try left before the key locks." : "\($0) tries left before the key locks." }
                     ?? "Enter the key’s PIN to see what it holds.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                }
            }
        case .signins:
            if signins.isEmpty {
                Text("No sign-ins are stored on this key.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(signins) { signin in
                            HStack(spacing: 10) {
                                Monogram(site: signin.site)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(signin.site).lineLimit(1)
                                    Text(signin.user.isEmpty ? "No username" : signin.user)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                RemoveButton(help: "Remove this sign-in from the key") {
                                    removing = signin
                                }
                            }
                            .padding(.vertical, 6)
                            if signin.id != signins.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(maxHeight: 260)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
        case .fingerprints:
            if fingerprints.isEmpty {
                Text("No fingerprints are on this key yet.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(fingerprints) { print in
                            HStack(spacing: 10) {
                                Image(systemName: "touchid")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26)
                                Text(print.name.isEmpty ? "Unnamed fingerprint" : print.name)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Button {
                                    name = print.name
                                    renaming = print
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .help("Rename this fingerprint")
                                RemoveButton(help: "Remove this fingerprint from the key") {
                                    removingPrint = print
                                }
                            }
                            .padding(.vertical, 6)
                            if print.id != fingerprints.last?.id { Divider() }
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(maxHeight: 260)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .enrolling:
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.1), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.smooth, value: progress)
                    Image(systemName: "touchid")
                        .font(.system(size: 24))
                        .foregroundStyle(progress > 0 ? Color.accentColor : .secondary)
                }
                .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(remaining.map { $0 == 1 ? "Touch the sensor once more." : "Touch the sensor \($0) more times." }
                         ?? "Touch the sensor on your key.")
                    Text(hint.isEmpty ? "Lift your finger between touches, and move it a little each time." : hint)
                        .font(.system(size: 12))
                        .foregroundStyle(hint.isEmpty ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 6)
        case .pin:
            VStack(alignment: .leading, spacing: 10) {
                if hasPin {
                    PINField(label: "Current PIN", text: $current)
                }
                PINField(label: hasPin ? "New PIN" : "PIN", text: $new)
                PINField(label: "Confirm", text: $again)
                Text(pinHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .done(let message), .failed(let message):
            Label {
                Text(message).fixedSize(horizontal: false, vertical: true)
            } icon: {
                if case .done = step {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }

    private var waitingTitle: String {
        switch step {
        case .working: task == .signins || task == .fingerprints ? "Reading your security key…" : "Touch your security key."
        case .confirm: "Touch your security key again to reset it."
        default: "Plug in your security key and touch it."
        }
    }

    private var waitingDetail: String? {
        switch step {
        case .confirm: "This erases its PIN and every sign-in on it. Sites you use it with won’t recognize it anymore."
        case .touch where task == .reset: "Keys reset only in the first seconds after they’re plugged in, so plug it in now."
        default: nil
        }
    }

    private var pinHint: String {
        var hint = "At least \(minLength) characters."
        if hasPin, let retries {
            hint += retries == 1 ? " 1 try left before the key locks." : " \(retries) tries left before the key locks."
        }
        return hint
    }

    /// How much of a fingerprint is in, from 0 to 1.
    private var progress: Double {
        guard let remaining, let total, total > 0 else { return 0 }
        return Double(total - remaining) / Double(total)
    }

    private var canSave: Bool {
        new.count >= minLength && new == again && (!hasPin || !current.isEmpty)
    }

    @ViewBuilder private var footer: some View {
        HStack {
            Spacer()
            switch step {
            case .done, .failed:
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            case .pin:
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            case .unlock:
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Continue", action: unlock)
                    .keyboardShortcut(.defaultAction)
                    .disabled(current.count < minLength)
            case .signins:
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            case .fingerprints:
                Button("Add Fingerprint", action: enroll)
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            case .enrolling:
                Button("Cancel", role: .cancel) { store.command("security_key_enroll_cancel") }
                    .keyboardShortcut(.cancelAction)
            default:
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
            }
        }
    }

    private func start(_ task: Task) {
        self.task = task
        error = nil
        step = .touch
        switch task {
        case .pin: store.command("security_key_pin")
        case .reset: store.command("security_key_reset")
        case .signins: store.command("security_key_signins")
        case .fingerprints: store.command("security_key_fingerprints")
        }
    }

    private func enroll() {
        remaining = nil
        total = nil
        hint = ""
        let reply = store.request("security_key_enroll")
        if !reply.ok { error = reply.error }
    }

    private func unlock() {
        let reply = store.request("security_key_unlock", current)
        current = ""
        if reply.ok {
            error = nil
            step = .working
        } else {
            error = reply.error
        }
    }

    private func save() {
        if new != again {
            error = "The new PINs don’t match."
            return
        }
        let reply = store.request(
            "security_key_set_pin", ["old": hasPin ? current : "", "new": new])
        if reply.ok {
            error = nil
            step = .working
        } else {
            error = reply.error
        }
    }

    private func receive(_ event: Store.SecurityKeyEvent) {
        switch event.step {
        case "pin":
            hasPin = event.hasPin
            retries = event.retries
            minLength = event.minLength
            step = .pin
        case "pin_wrong":
            retries = event.retries
            current = ""
            error = "That PIN is wrong."
            step = .pin
        case "confirm":
            step = .confirm
        case "unlock":
            retries = event.retries
            minLength = event.minLength
            error = event.again ? "That PIN is wrong." : nil
            step = .unlock
        case "signins":
            signins = event.signins
            error = event.message.isEmpty ? nil : event.message
            step = .signins
        case "fingerprints":
            fingerprints = event.fingerprints
            maxName = event.maxName
            error = event.message.isEmpty ? nil : event.message
            step = .fingerprints
            if let added = event.added, let print = fingerprints.first(where: { $0.id == added }) {
                name = ""
                renaming = print
            }
        case "enrolling":
            remaining = event.remaining
            total = event.total ?? total
            hint = event.hint
            step = .enrolling
        case "done":
            step = .done(event.message)
        default:
            step = .failed(event.message)
        }
    }
}

/// A big row that starts one of the sheet's tasks.
private struct Choice: View {
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22)
                    .foregroundStyle(.secondary)
                Labelled(title: title, detail: detail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(hover ? 0.09 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct PINField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            SecureField(label, text: $text)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
        }
    }
}
