// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Stead's Settings window, loaded by the browser process as
// libstead_settings.dylib. Chromium owns every value: it sends a snapshot as
// JSON, and each change goes back as a small JSON action that it applies and
// answers with a fresh snapshot. All entry points run on the main thread.

import AppKit
import SwiftUI

public typealias SteadSettingsActionFn =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void

/// Shows the window (creating it once) with `json` as its state.
@_cdecl("stead_settings_show_v1")
public func steadSettingsShow(
    _ json: UnsafePointer<CChar>?, _ action: SteadSettingsActionFn?,
    _ context: UnsafeMutableRawPointer?
) {
    MainActor.assumeIsolated {
        let store = Store.shared
        if let action {
            store.send = { message in
                message.withCString { action(context, $0) }
            }
        }
        store.load(json)
        SettingsWindow.shared.show()
    }
}

/// Replaces the window's state; ignored while it isn't open.
@_cdecl("stead_settings_update_v1")
public func steadSettingsUpdate(_ json: UnsafePointer<CChar>?) {
    MainActor.assumeIsolated {
        Store.shared.load(json)
    }
}

/// Closes the window, as when its profile goes away.
@_cdecl("stead_settings_close_v1")
public func steadSettingsClose() {
    MainActor.assumeIsolated {
        SettingsWindow.shared.close()
    }
}

struct Snapshot: Decodable {
    struct Profile: Decodable {
        var name = ""
    }
    struct Engine: Decodable, Identifiable, Hashable {
        var id: String
        var name: String
        var keyword: String
    }
    struct Extension: Decodable, Identifiable {
        var id: String
        var name: String
        var version: String
        var description: String
        var icon: String
        var enabled: Bool
        var removable: Bool
    }

    var profile = Profile()
    var version = ""
    var defaultBrowser = "unknown"
    var startup = "restore"
    var downloadDir = ""
    var askDownload = false
    var engine = ""
    var engines: [Engine] = []
    var siteSearch: [Engine] = []
    var suggest = true
    var blockThirdPartyCookies = true
    var httpsFirst = false
    var dnt = false
    var blockPopups = true
    var notifications = true
    var savePasswords = true
    var autosignin = true
    var autofillAddresses = true
    var autofillCards = true
    var zoom = 100
    var fontSize = 16
    var extensions: [Extension] = []
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var state = Snapshot()
    @Published var loaded = false
    var send: (String) -> Void = { _ in }

    func load(_ json: UnsafePointer<CChar>?) {
        guard let json else { return }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            state = try decoder.decode(Snapshot.self, from: Data(String(cString: json).utf8))
            loaded = true
        } catch {
            NSLog("Stead settings: unreadable snapshot: \(error)")
        }
    }

    /// Changes one value; Chromium answers with a new snapshot.
    func set(_ key: String, _ value: Any) {
        post(["set": key, "value": value])
    }

    func command(_ name: String, _ value: Any = "") {
        post(["command": name, "value": value])
    }

    func open(_ url: String) {
        command("open", url)
    }

    private func post(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8)
        else { return }
        send(text)
    }

    /// A two-way binding onto one snapshot value.
    func binding<T>(_ path: WritableKeyPath<Snapshot, T>, _ key: String) -> Binding<T> {
        Binding(
            get: { self.state[keyPath: path] },
            set: { value in
                // Show the change at once; the answer confirms or corrects it.
                self.state[keyPath: path] = value
                self.set(key, value)
            })
    }
}
