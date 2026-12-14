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

/// A reply to a request, or an event outside the snapshot.
@_cdecl("stead_settings_event_v1")
public func steadSettingsEvent(_ json: UnsafePointer<CChar>?) {
    MainActor.assumeIsolated {
        guard let json,
              let object = try? JSONSerialization.jsonObject(with: Data(String(cString: json).utf8)),
              let event = object as? [String: Any]
        else { return }
        Store.shared.receive(event)
    }
}

/// The address bar's search: the few settings named like `query`, as a JSON
/// list of {id, title, where}. Free it with stead_settings_free_v1.
@_cdecl("stead_settings_search_v1")
public func steadSettingsSearch(_ query: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    let text = query.map { String(cString: $0) } ?? ""
    let json: String? = MainActor.assumeIsolated {
        let found = SettingsSearch.search(text, in: SettingsSearch.entries(Store.shared.state))
            // Only what's named that way, not words on the way to a search
            // ("cook" isn't Cookies yet): an address bar shows few rows.
            .filter { ($0.score >= 1000 || ($0.score >= 800 && text.count >= 6)) && $0.entry.page != .experiments }
            .prefix(2)
            .map { ["id": $0.entry.id, "title": $0.entry.title, "where": $0.entry.breadcrumb] }
        guard let data = try? JSONSerialization.data(withJSONObject: Array(found)) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    return json.flatMap { strdup($0) }
}

@_cdecl("stead_settings_free_v1")
public func steadSettingsFree(_ json: UnsafeMutablePointer<CChar>?) {
    free(json)
}

/// Closes the window, as when its profile goes away.
@_cdecl("stead_settings_close_v1")
public func steadSettingsClose() {
    MainActor.assumeIsolated {
        SettingsWindow.shared.close()
    }
}

/// Instantiates the deferred Settings window and SwiftUI view hierarchy
/// offscreen so the first Cmd+, opens in a single frame.
@_cdecl("stead_settings_prewarm_v1")
public func steadSettingsPrewarm() {
    MainActor.assumeIsolated {
        SettingsWindow.shared.prewarm()
    }
}

struct Snapshot: Codable {
    struct Profile: Codable {
        var name = ""
        /// A Chromium avatar's index, or -1 for initials.
        var avatar = -1
        var avatarPng = ""
    }
    /// Every profile (a space's data) on this Mac; `current` is the one
    /// whose settings show.
    struct ProfileItem: Codable, Identifiable {
        var path: String
        var name: String
        var avatarPng: String
        var current: Bool
        var id: String { path }
    }
    /// A space, in the browser's order; `profile` is the path of the
    /// profile whose data its tabs use, which spaces can share. `color` is
    /// a `SpaceColor` name; "" is gray.
    struct SpaceItem: Codable, Identifiable, Equatable {
        var id: String
        var name: String
        var color = ""
        var profile: String
    }
    struct Engine: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var keyword: String
        var url = ""
        var active = true
        var canEdit = false
        var canRemove = false
        var canDefault = false
        /// The site's icon, when Stead has been there.
        var icon: Data?
    }
    struct Extension: Codable, Identifiable {
        var id: String
        var name: String
        var version: String
        var description: String
        var icon: String
        var enabled: Bool
        var removable: Bool
        var siteAccess = "none"
        var sites: [String] = []
        var permissions: [String] = []
        var incognito = false
        var canIncognito = false
        var fileAccess = false
        var wantsFileAccess = false
        var options = false
        var unpacked = false
        var path = ""
        var webStore = false
        var commands: [ExtensionCommand] = []
        var errors: [ExtensionError] = []
    }
    /// One thing the extension's error console caught.
    struct ExtensionError: Codable, Hashable {
        var id: Int
        /// "error", "warning" or "info".
        var level: String
        var message: String
        var source: String
        /// The page it happened on, or the manifest key at fault.
        var context: String
        var count: Int
        var stack: [StackFrame]
    }
    struct StackFrame: Codable, Hashable {
        var function: String
        var source: String
        var line: Int
        var column: Int
    }
    struct ExtensionCommand: Codable, Hashable {
        var name: String
        var description: String
        /// "⇧⌘Y", or empty when it has none.
        var shortcut: String
        var global: Bool
    }
    var developerMode = false
    var extensionsUpdating = false
    struct Password: Codable, Identifiable, Hashable {
        var id: String
        var site: String
        var url: String
        var username: String
        var hasNote: Bool
        /// What the checkup found: "leaked", "weak" or "reused".
        var issues: [String] = []
    }
    struct Address: Codable, Identifiable, Hashable {
        struct Fields: Codable, Hashable {
            var name = ""
            var company = ""
            var street = ""
            var city = ""
            var state = ""
            var zip = ""
            var country = ""
            var phone = ""
            var email = ""
        }
        var id: String
        var fields: Fields
    }
    struct Card: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var nickname: String
        var network: String
        var lastFour: String
        var month: Int
        var year: Int
        var local: Bool
        var expired: Bool
    }
    struct NeverSaved: Codable, Identifiable, Hashable {
        var id: String
        var site: String
    }
    struct Site: Codable, Identifiable {
        struct Exception: Codable, Hashable {
            var pattern: String
            var secondary = "*"
            var value: String
        }
        var id: String
        var `default`: String
        var managed = false
        var exceptions: [Exception] = []
    }

    // General
    var profile = Profile()
    var version = ""
    var defaultBrowser = "unknown"
    var startup = "restore"
    var startupUrls: [String] = []
    var downloadDir = ""
    var askDownload = false
    struct Language: Codable, Hashable, Identifiable {
        var code: String
        var name: String
        var id: String { code }
    }
    var languages: [Language] = []
    var spellcheck = false
    var focusHighlight = false
    var caretBrowsing = false
    var tabsToLinks = false
    /// 0 follows the Mac, 1 light, 2 dark.
    var colorScheme = 0
    var ntpShortcuts = true
    var ntpOwnShortcuts = false
    var ntpBackground = false
    var ntpBackgroundAllowed = true
    var autoOpen = false
    var confirmQuit = false
    // System and performance
    var hardwareAcceleration = true
    var backgroundApps = false
    var relaunchNeeded = false
    /// ungoogled-chromium's flags shown as settings, by internal name: 0 or 1
    /// for a switch, the option's index for a choice.
    var flags: [String: Int] = [:]
    // Downloads, newest first
    struct Download: Codable, Identifiable, Equatable {
        var id: String
        var name: String
        var path: String
        var url: String
        /// "running", "done", "cancelled" or "failed".
        var state: String
        var received: Double
        var total: Double
        var speed: Double
        var paused: Bool
        /// The file was moved or deleted since.
        var removed: Bool
        var resumable: Bool
        /// Waits for a yes before it finishes: its type can harm a Mac.
        var dangerous: Bool
        var started: Double
    }
    var downloads: [Download] = []
    var downloadBubble = true
    var profiles: [ProfileItem] = []
    var spaces: [SpaceItem] = []
    var flagsRelaunch = false
    var memorySaver = false
    var memorySaverLevel = 1
    var keepActive: [String] = []
    var energySaver = 1
    // Appearance
    var zoom = 100
    struct ZoomSite: Codable, Hashable, Identifiable {
        var host: String
        var zoom: Int
        var id: String { host }
    }
    var zoomSites: [ZoomSite] = []
    var fontSize = 16
    var minimumFontSize = 0
    var fontStandard = ""
    var fontSerif = ""
    var fontSans = ""
    var fontFixed = ""
    // Search
    var suggest = true
    var engine = ""
    var engineManaged = false
    var engines: [Engine] = []
    var siteSearch: [Engine] = []
    // Privacy
    var dnt = false
    var httpsFirst = false
    var cookies = 1
    var clearOnExit = false
    var preload = false
    var secureDns = "automatic"
    var secureDnsTemplates = ""
    var secureDnsManaged = false
    var sites: [Site] = []
    var pdfExternal = false
    var protectedContent = true
    var revokeUnused = false
    var widevineVersion = ""
    var widevineInstalling = false
    struct Handler: Codable, Hashable {
        var `protocol`: String
        var url: String
        var host: String
        var `default`: Bool
    }
    struct HandlerGroup: Codable, Hashable {
        var `protocol`: String
        var handlers: [Handler]
    }
    var handlersEnabled = true
    var handlers: [HandlerGroup] = []
    var handlersIgnored: [Handler] = []
    // Passwords and autofill
    var savePasswords = true
    var autosignin = true
    var autofillAddresses = true
    var autofillCards = true
    var canMakePayment = true
    var saveCvc = true
    var cardReauth = false
    var passwordsReady = false
    var passwords: [Password] = []
    var neverSaved: [NeverSaved] = []
    var autofillReady = false
    var addresses: [Address] = []
    var cards: [Card] = []
    // Extensions
    var extensions: [Extension] = []
    // Import
    struct ImportSource: Codable, Hashable {
        var index: Int
        var name: String
        var profile: String
        var items: [String]
    }
    var importDetected = false
    var importSources: [ImportSource] = []
    var importing = false
    // Website data
    struct SiteData: Codable, Identifiable {
        var site: String
        var size: Double
        var cookies: Int
        var id: String { site }
    }
    var siteDataState = "idle"
    var siteData: [SiteData] = []

    func site(_ id: String) -> Site? {
        sites.first { $0.id == id }
    }
}

/// What a request got back: "ok", and "error" when it isn't.
struct Reply {
    var ok: Bool
    var error: String?
    var values: [String: Any] = [:]
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    func loadExperiments() {
        let list = request("experiments").values["experiments"] as? [[String: Any]] ?? []
        experiments = list.compactMap(ExperimentsPage.experiment)
    }

    @Published var state = Snapshot()
    /// chrome://flags, read the first time anyone searches.
    @Published var experiments: [ExperimentsPage.Experiment]?
    @Published var loaded = false
    /// The page on show, which Chromium can also pick (a chrome://settings link).
    @Published var page: Page = .general
    /// Within Websites, the permission on show.
    @Published var site: String?
    /// A search a link asked for (chrome://settings?search=…).
    @Published var find: Find?
    struct Find: Equatable {
        let text: String
        let token = UUID()
    }

    /// Where the window is: a page, within Websites what it shows, and for
    /// a space's pages which space, and the profile holding its data.
    struct Place: Equatable {
        var page: Page
        var site: String?
        var profile: String?
        var space: String?
    }
    var place: Place {
        Place(
            page: page, site: site,
            profile: page.perProfile ? viewing ?? shownProfile?.path : nil,
            space: page.perProfile ? shownSpace?.id : nil)
    }
    /// The profile asked for, which Chromium may still be loading.
    @Published var viewing: String?
    /// The space whose page was opened, of those on the shown profile.
    @Published var viewingSpace: String?

    /// The profile whose data's pages show.
    var shownProfile: Snapshot.ProfileItem? {
        state.profiles.first(where: \.current)
    }

    /// The space on show: the one opened, else its profile's first.
    var shownSpace: Snapshot.SpaceItem? {
        let path = viewing ?? shownProfile?.path
        let mine = state.spaces.filter { $0.profile == path }
        return mine.first { $0.id == viewingSpace } ?? mine.first
    }

    /// The other spaces sharing `space`'s data.
    func sharing(_ space: Snapshot.SpaceItem) -> [Snapshot.SpaceItem] {
        state.spaces.filter { $0.profile == space.profile && $0.id != space.id }
    }

    /// Opens a space's page, with its data's settings.
    func showSpace(_ space: Snapshot.SpaceItem) {
        if viewingSpace != space.id { viewingSpace = space.id }
        if space.profile != (viewing ?? shownProfile?.path) {
            viewing = space.profile
            command("profile_view", space.profile)
        }
        if page != .profile { page = .profile }
        if site != nil { site = nil }
    }
    /// Places to go Back and Forward to, nearest last.
    @Published private(set) var back: [Place] = []
    @Published private(set) var forward: [Place] = []
    private var stepping = false

    /// Records leaving `old`, unless Back or Forward is what moved.
    func went(from old: Place) {
        if stepping {
            stepping = false
            return
        }
        back.append(old)
        if back.count > 50 { back.removeFirst() }
        forward.removeAll()
    }

    func goBack() {
        guard let target = back.popLast() else { return }
        forward.append(place)
        go(to: target)
    }

    func goForward() {
        guard let target = forward.popLast() else { return }
        back.append(place)
        go(to: target)
    }

    private func go(to target: Place) {
        guard target != place else { return }
        stepping = true
        if let profile = target.profile, profile != (viewing ?? shownProfile?.path) {
            viewing = profile
            command("profile_view", profile)
        }
        if let space = target.space, space != viewingSpace { viewingSpace = space }
        page = target.page
        site = target.site
    }

    /// The setting a search result asked to see: its page scrolls to the row
    /// with this title and lights it for a moment.
    @Published var reveal: Reveal?
    /// The reveal a row has already answered.
    var revealed: UUID?
    struct Reveal: Equatable {
        let key: String
        let token = UUID()
    }

    /// Opens a search result: its page, and the row itself.
    func open(_ entry: SettingEntry) {
        page = entry.page
        site = entry.site
        if let sheet = entry.sheet {
            self.sheet = sheet
            reveal = nil
            return
        }
        guard entry.site == nil, !entry.isPage else {
            reveal = nil
            return
        }
        let shown = Reveal(key: SettingsSearch.normalized(entry.title))
        reveal = shown
        // Once lit, the row is just a row again, even on the next visit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.reveal == shown { self?.reveal = nil }
        }
    }
    /// A sheet a link asked for, such as "clear" on Privacy; the page
    /// presents it and sets this back to nil.
    @Published var sheet: String?
    /// Bumped each time browsing data finishes clearing.
    @Published var cleared = 0
    /// The last import Chromium ran: true when something came over. Set
    /// back to nil before starting one.
    @Published var imported: Bool?
    /// Bumped each time settings are reset to their defaults.
    @Published var resets = 0
    /// What the last password import or export came to, to tell the person.
    @Published var passwordsMessage: PasswordsMessage?
    struct PasswordsMessage: Equatable {
        var title: String
        var detail: String
    }
    /// Why the last unpacked extension didn't load.
    @Published var extensionError: String?
    /// The latest word from a security key the window is talking to.
    /// The latest page of a history query.
    @Published var history: HistoryResult?
    struct HistoryResult: Equatable {
        let id = UUID()
        var text: String
        /// More rows of the query already shown, to go after them.
        var append: Bool
        var more: Bool
        var entries: [HistoryEntry]
    }
    struct HistoryEntry: Equatable, Identifiable {
        var url: String
        var title: String
        var time: Date
        var icon: Data?
        var id: String { "\(url) \(time.timeIntervalSince1970)" }
    }
    /// Counts deletions made elsewhere, like clearing browsing data.
    @Published var historyChanged = 0
    /// Counts bookmark changes, so a shown folder asks for itself again.
    @Published var bookmarksChanged = 0
    /// When extensions were last checked for updates from this window.
    @Published var extensionsChecked: Date?
    /// Set when a Widevine download didn’t give a module.
    @Published var widevineFailed = false
    /// How the last bookmark export went.
    @Published var bookmarksExported: Exported?
    struct Exported: Equatable {
        let id = UUID()
        var ok: Bool
    }

    @Published var securityKey: SecurityKeyEvent?
    struct SecurityKeyEvent: Equatable {
        let id = UUID()
        /// "pin", "pin_wrong", "confirm", "done" or "failed".
        var step: String
        var message = ""
        var hasPin = false
        var retries: Int?
        var minLength = 4
        /// The PIN was asked for before: the last one was wrong.
        var again = false
        var signins: [SecurityKeySignin] = []
        var fingerprints: [SecurityKeyFingerprint] = []
        /// The longest name the key keeps for a fingerprint.
        var maxName = 0
        /// A fingerprint just added, to name.
        var added: String?
        /// Touches left while adding a fingerprint, and how many in all.
        var remaining: Int?
        var total: Int?
        /// What to do differently on the next touch.
        var hint = ""
    }
    struct SecurityKeyFingerprint: Equatable, Identifiable {
        var id: String
        var name: String
    }
    struct SecurityKeySignin: Equatable, Identifiable {
        var id: String
        var site: String
        var user: String
    }

    var send: (String) -> Void = { _ in }
    private var nextRequest = 1
    private var replies: [Int: [String: Any]] = [:]
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
    /// Snapshot keys missing from what Chromium sends keep these values.
    private lazy var defaults: [String: Any] = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        guard let data = try? encoder.encode(Snapshot()),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }()

    /// The last snapshot as sent: an unchanged one is skipped, so nothing
    /// redraws when a request changed nothing.
    private var lastSnapshot = Data()

    func load(_ json: UnsafePointer<CChar>?) {
        guard let json else { return }
        let started = Date()
        let bytes = Data(bytes: json, count: strlen(json))
        if bytes == lastSnapshot, loaded { return }
        lastSnapshot = bytes
        defer {
            let took = Date().timeIntervalSince(started) * 1000
            if took > 4 { NSLog("Stead settings: snapshot of %d bytes took %.1f ms", bytes.count, took) }
        }
        // Fast path: single-pass decode when Chromium sent all snapshot keys.
        do {
            state = try decoder.decode(Snapshot.self, from: bytes)
            loaded = true
            return
        } catch DecodingError.keyNotFound {
            // Fall back to merging defaults for partial snapshots.
        } catch {
            NSLog("Stead settings: unreadable snapshot: \(error)")
            return
        }
        guard let incoming = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
        else { return }
        let merged = defaults.merging(incoming) { $1 }
        do {
            let data = try JSONSerialization.data(withJSONObject: merged)
            state = try decoder.decode(Snapshot.self, from: data)
            loaded = true
        } catch {
            NSLog("Stead settings: unreadable snapshot: \(error)")
        }
    }

    func receive(_ event: [String: Any]) {
        if let id = event["reply"] as? Int {
            replies[id] = event
            return
        }
        switch event["event"] as? String {
        case "page":
            if let target = event["page"] as? String { show(target) }
        case "profile_shown":
            if let path = event["path"] as? String { viewing = path }
        case "cleared":
            cleared += 1
        case "extensions_updated":
            extensionsChecked = Date()
        case "widevine_installed":
            widevineFailed = !(event["ok"] as? Bool ?? false)
        case "extension_load_failed":
            extensionError = event["error"] as? String ?? "The extension didn’t load."
        case "reset":
            resets += 1
        case "imported":
            imported = event["ok"] as? Bool ?? false
        case "passwords_exported":
            let ok = event["ok"] as? Bool ?? false
            passwordsMessage = ok
                ? PasswordsMessage(
                    title: "Passwords exported",
                    detail: "Anyone who can open the file can read them. Delete it once you’ve imported them elsewhere.")
                : PasswordsMessage(
                    title: "Passwords weren’t exported",
                    detail: event["error"] as? String ?? "")
        case "security_key":
            securityKey = SecurityKeyEvent(
                step: event["step"] as? String ?? "failed",
                message: event["message"] as? String ?? "",
                hasPin: event["has_pin"] as? Bool ?? false,
                retries: event["retries"] as? Int,
                minLength: event["min_length"] as? Int ?? 4,
                again: event["again"] as? Bool ?? false,
                signins: (event["signins"] as? [[String: Any]] ?? []).map {
                    SecurityKeySignin(
                        id: $0["id"] as? String ?? "", site: $0["site"] as? String ?? "",
                        user: $0["user"] as? String ?? "")
                },
                fingerprints: (event["fingerprints"] as? [[String: Any]] ?? []).map {
                    SecurityKeyFingerprint(
                        id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "")
                },
                maxName: event["max_name"] as? Int ?? 0,
                added: event["added"] as? String,
                remaining: event["remaining"] as? Int,
                total: event["total"] as? Int,
                hint: event["hint"] as? String ?? "")
        case "history":
            history = HistoryResult(
                text: event["text"] as? String ?? "",
                append: event["append"] as? Bool ?? false,
                more: event["more"] as? Bool ?? false,
                entries: (event["entries"] as? [[String: Any]] ?? []).map {
                    HistoryEntry(
                        url: $0["url"] as? String ?? "",
                        title: $0["title"] as? String ?? "",
                        time: Date(timeIntervalSince1970: ($0["time"] as? Double ?? 0) / 1000),
                        icon: ($0["icon"] as? String).flatMap { Data(base64Encoded: $0) })
                })
        case "history_changed":
            historyChanged += 1
        case "bookmarks_changed":
            bookmarksChanged += 1
        case "bookmarks_exported":
            bookmarksExported = Exported(ok: event["ok"] as? Bool ?? false)
        case "passwords_imported":
            if event["ok"] as? Bool ?? false {
                let count = event["imported"] as? Int ?? 0
                let skipped = event["skipped"] as? Int ?? 0
                var detail = count == 1 ? "1 password came over." : "\(count) passwords came over."
                if skipped > 0 {
                    detail += skipped == 1
                        ? " 1 was already saved or couldn’t be read."
                        : " \(skipped) were already saved or couldn’t be read."
                }
                passwordsMessage = PasswordsMessage(title: "Passwords imported", detail: detail)
            } else {
                passwordsMessage = PasswordsMessage(
                    title: "Passwords weren’t imported",
                    detail: event["error"] as? String ?? "")
            }
        default:
            break
        }
    }

    /// Shows a page by name: "search", or "sites/location" for a permission.
    func show(_ target: String) {
        if target.hasPrefix("find:") {
            find = Find(text: String(target.dropFirst(5)))
            return
        }
        // A setting the address bar found.
        if target.hasPrefix("open:") {
            let id = String(target.dropFirst(5))
            if let entry = SettingsSearch.entries(state, experiments: experiments ?? []).first(where: { $0.id == id }) {
                open(entry)
            }
            return
        }
        let parts = target.split(separator: "/", maxSplits: 1).map(String.init)
        guard let first = parts.first, let page = Page(rawValue: first) else { return }
        // "profile/<id>": that space's page, as its menu in the sidebar asks.
        if page == .profile, parts.count > 1 {
            if let space = state.spaces.first(where: { $0.id == parts[1] }) {
                showSpace(space)
            } else {
                self.page = page
            }
            site = nil
            sheet = nil
            return
        }
        self.page = page
        site = page == .sites && parts.count > 1 ? parts[1] : nil
        sheet = page != .sites && parts.count > 1 ? parts[1] : nil
    }

    /// Changes one value; Chromium answers with a new snapshot.
    func set(_ key: String, _ value: Any) {
        post(["set": key, "value": value])
    }

    func command(_ name: String, _ value: Any = "") {
        post(["command": name, "value": value])
    }

    /// Sends a command and waits for its reply, which Chromium gives before
    /// the call returns.
    @discardableResult
    func request(_ name: String, _ value: Any = "") -> Reply {
        let id = nextRequest
        nextRequest += 1
        post(["command": name, "value": value, "id": id])
        guard let reply = replies.removeValue(forKey: id) else {
            return Reply(ok: false, error: "Stead didn’t answer.")
        }
        return Reply(
            ok: reply["ok"] as? Bool ?? false, error: reply["error"] as? String,
            values: reply)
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

    /// A flag's switch; `inverted` for settings that say the opposite.
    func flag(_ name: String, inverted: Bool = false) -> Binding<Bool> {
        Binding(
            get: { (self.state.flags[name] ?? 0 != 0) != inverted },
            set: { on in
                let value = on != inverted ? 1 : 0
                self.state.flags[name] = value
                self.set("flag:\(name)", value)
            })
    }

    /// A flag's chosen option, by index.
    func flagChoice(_ name: String) -> Binding<Int> {
        Binding(
            get: { self.state.flags[name] ?? 0 },
            set: { value in
                self.state.flags[name] = value
                self.set("flag:\(name)", value)
            })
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
