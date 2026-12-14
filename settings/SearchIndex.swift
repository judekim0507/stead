// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// One setting search can find: a row on a page, by the title it shows.
/// `terms` are the other words people use for it. `site` opens a page nested
/// in Websites. `tools/settings-index.py --check` lists titled rows that
/// aren't here yet.
struct SettingEntry: Identifiable, Hashable {
    let page: Page
    let title: String
    var detail: String? = nil
    var section: String? = nil
    var terms: [String] = []
    var site: String? = nil
    var symbol: String? = nil
    /// The page itself, found by its name or what it holds.
    var isPage = false
    /// A sheet the page opens for it, such as an extension's details.
    var sheet: String? = nil
    /// Its own picture, in place of the page's symbol.
    var image: Image? = nil
    /// An answer, not a place: something Chrome has that Stead doesn't,
    /// and what to do instead. Opening it does nothing.
    var isNote = false

    enum Image: Hashable {
        case favicon(Data?, host: String)
        case file(String)
    }

    var id: String { "\(page.rawValue)/\(site ?? "")/\(sheet ?? "")/\(title)\(isPage ? "/page" : "")" }

    /// Page › Section, as a result shows where it lives.
    var breadcrumb: String {
        if isPage { return "Page" }
        if isNote { return "Not in Stead" }
        var parts = [page.title]
        if let site, let kind = SiteKind.named(site), kind.title != title { parts.append(kind.title) }
        if site == "handlers", section == nil { parts.append(HandlersPage.title) }
        if let section, section != page.title, section != parts.last { parts.append(section) }
        return parts.joined(separator: " › ")
    }
}

extension SettingEntry {
    private static func e(
        _ page: Page, _ title: String, _ detail: String? = nil, section: String? = nil,
        _ terms: [String] = []
    ) -> SettingEntry {
        SettingEntry(page: page, title: title, detail: detail, section: section, terms: terms)
    }

    private static func e(
        _ page: Page, _ title: String, section: String? = nil, _ terms: [String]
    ) -> SettingEntry {
        SettingEntry(page: page, title: title, section: section, terms: terms)
    }

    /// What people look for from Chrome that Stead leaves out.
    private static let notes: [SettingEntry] = [
        SettingEntry(
            page: .about, title: "Sync and Google Account",
            detail: "Stead doesn’t sign in to Google: your data stays on this Mac. Export passwords and bookmarks to move them.",
            terms: ["sync", "google account", "sign in to chrome", "chrome sync", "turn on sync", "signed in"],
            symbol: "person.crop.circle.badge.xmark", isNote: true),
        SettingEntry(
            page: .about, title: "Safe Browsing",
            detail: "Stead doesn’t send the pages you visit to Google to check them.",
            terms: ["safe browsing", "enhanced protection", "standard protection", "phishing", "malware"],
            symbol: "checkmark.shield", isNote: true),
        SettingEntry(
            page: .about, title: "Home button",
            detail: "Stead has no home button. General › Open with picks what a new window shows.",
            terms: ["home button", "show home button", "home page button"],
            symbol: "house", isNote: true),
    ]

    static let all: [SettingEntry] = notes + Page.allCases.map { page in
        SettingEntry(page: page, title: page.title, terms: [page.label] + page.keywords, isPage: true)
    } + pages + SiteKind.all.map { kind in
        SettingEntry(
            page: .sites, title: kind.title, detail: kind.detail, section: "Permissions",
            terms: ["permission", "allow", "block", kind.id.replacingOccurrences(of: "_", with: " ")]
                + (extraSiteTerms[kind.id] ?? []),
            site: kind.id, symbol: kind.symbol)
    }

    private static let extraSiteTerms: [String: [String]] = [
        "location": ["gps", "where i am", "geolocation"],
        "idle": ["idle detection", "away", "screen lock"],
        "camera": ["webcam", "video call"],
        "microphone": ["mic", "audio input", "voice"],
        "notifications": ["push", "alerts", "spam"],
        "popups": ["pop up", "redirects", "new windows"],
        "javascript": ["js", "scripts"],
        "cookies": ["third party cookies", "tracking", "site data"],
        "ads": ["advertising", "adblock"],
        "sound": ["mute", "audio", "autoplay", "autoplay videos"],
        "clipboard": ["copy", "paste"],
        "downloads": ["multiple downloads"],
        "insecure_content": ["mixed content", "http"],
        "auto_pip": ["pip", "floating video"],
        "usb": ["devices", "webusb"],
        "hid": ["gamepad", "controller"],
        "midi": ["music", "keyboard"],
        "file_editing": ["file system"],
        "sign_in": ["fedcm", "sign in with google", "login"],
        "local_network": ["lan", "router"],
        "storage_access": ["embedded", "iframe"],
        "v8_optimizer": ["jit", "javascript speed"],
    ]

    private static let pages: [SettingEntry] = [
        // General
        e(.general, "Default browser", "Open links from other apps in Stead.", section: "Default Browser", ["make default", "default browser", "set as default"]),
        e(.general, "Open with", "What Stead shows when it launches.", section: "On Launch", ["startup", "on start", "restore tabs", "continue where you left off", "reopen", "home page", "homepage", "launch"]),
        e(.general, "Save files to", "Where downloads go.", section: "Downloads", ["download folder", "download location", "downloads"]),
        e(.general, "Ask where to save each file", section: "Downloads", ["save as", "download prompt"]),
        e(.general, "Some file types open automatically", section: "Downloads", ["auto open", "open after download"]),
        e(.general, "Languages", "The languages pages are offered in.", section: "Languages", ["language", "accept languages", "translate", "locale"]),
        e(.general, "Check spelling while typing", section: "Languages", ["spellcheck", "spell check", "spelling", "autocorrect", "dictionary"]),
        e(.general, "Ask before quitting with ⌘Q", section: "Quitting", ["quit", "warn before quitting", "cmd q", "command q", "confirm quit"]),

        // Spaces
        SettingEntry(
            page: .spaces, title: "New Space", detail: "A space with its own tabs, sharing another space’s data or keeping its own.",
            terms: ["add space", "create space", "new profile", "add profile", "create profile", "workspace"], sheet: "new"),
        e(.spaces, "Share data with another space", "History, passwords, extensions and sign-ins, shared or kept apart.", ["shared data", "same profile", "separate data", "own data", "profile", "sync between spaces"]),
        e(.spaces, "Reorder spaces", "Drag a space, or use its menu.", ["move space", "order", "sort spaces", "rearrange"]),
        e(.profile, "Color", "Each space’s dot in the sidebar.", ["colour", "space color", "tint", "dot", "edit space", "rename space"]),
        e(.profile, "Delete space", "Spaces that share its data keep it; the last one takes it along.", ["remove space", "delete profile", "remove profile"]),
        e(.profile, "Switch to this space", "Show this space in the current window.", ["open space", "switch profile", "switch space"]),
        e(.profile, "Import browsing data", "Bookmarks, history and passwords from Chrome, Arc, Safari and other browsers.", ["import", "migrate", "transfer", "switch from chrome", "other browsers", "bring over bookmarks"]),

        // Appearance
        e(.appearance, "Look", "For new tabs, and sites that have both a light and a dark design.", section: "Pages", ["dark mode", "light mode", "theme", "color scheme", "appearance", "night"]),
        e(.appearance, "Page zoom", "Sites you’ve zoomed keep their own zoom.", section: "Pages", ["zoom", "default zoom", "magnify", "scale", "bigger"]),
        e(.appearance, "Text size", section: "Pages", ["font size", "larger text", "bigger text"]),
        e(.appearance, "Smallest text", "Text never gets smaller than this.", section: "Pages", ["minimum font size", "tiny text"]),
        e(.appearance, "Zoomed Sites", section: "Zoomed Sites", ["per site zoom", "reset zoom"]),
        e(.appearance, "New Tab", "What a new tab shows.", section: "New Tab", ["new tab page", "ntp", "start page", "homepage"]),
        e(.appearance, "Show shortcuts", section: "New Tab", ["new tab page", "most visited", "tiles", "speed dial", "ntp"]),
        e(.appearance, "Shortcuts", section: "New Tab", ["most visited", "custom links", "my shortcuts"]),
        e(.appearance, "Background", section: "New Tab", ["wallpaper", "new tab image", "picture", "customize"]),
        e(.appearance, "Standard", section: "Fonts", ["font", "typeface", "default font", "custom fonts", "customize fonts"]),
        e(.appearance, "Serif", section: "Fonts", ["font", "typeface", "times"]),
        e(.appearance, "Sans-serif", section: "Fonts", ["font", "typeface", "helvetica", "arial"]),
        e(.appearance, "Monospace", section: "Fonts", ["font", "typeface", "fixed width", "code font", "courier"]),
        e(.appearance, "Highlight what has focus", section: "Accessibility", ["focus ring", "focus highlight", "a11y"]),
        e(.appearance, "Move through pages with a text cursor", section: "Accessibility", ["caret browsing", "caret", "f7", "a11y"]),
        e(.appearance, "Press Tab to move through links", section: "Accessibility", ["tab key", "keyboard navigation", "tab links", "a11y"]),
        e(.appearance, "Captions", section: "Accessibility", ["subtitles", "live caption", "closed captions", "a11y"]),
        e(.appearance, "More accessibility settings", section: "Accessibility", ["voiceover", "a11y", "screen reader"]),

        // Search
        e(.search, "Search engine", "What the address bar searches with.", ["default search", "google", "duckduckgo", "bing", "brave search", "ecosia", "kagi", "startpage"]),
        e(.search, "Suggest as you type", ["autocomplete", "search suggestions", "omnibox", "address bar suggestions"]),
        e(.search, "Let sites add search engines", ["opensearch", "auto add engines"]),
        e(.search, "Search Engines", section: "Search Engines", ["add search engine", "manage search engines", "custom search"]),
        e(.search, "Site Search", "Type a shortcut, then Tab, to search a site.", section: "Site Search", ["keyword", "tab to search", "shortcut", "site search"]),

        // Privacy
        e(.privacy, "Third-party cookies", section: "Tracking", ["cookies", "cross site tracking", "block cookies", "tracking", "trackers"]),
        e(.privacy, "Ask sites not to track you", section: "Tracking", ["do not track", "dnt", "gpc", "tracking"]),
        e(.privacy, "Tell sites the page you came from", section: "Tracking", ["referrer", "referer", "referral"]),
        e(.privacy, "Clear cookies when you quit", section: "Tracking", ["delete cookies on exit", "session cookies", "clear on exit"]),
        e(.privacy, "Preload pages", section: "Tracking", ["prefetch", "preload", "preloading", "prerender", "speed"]),
        e(.privacy, "Vary canvas images", section: "Fingerprinting", ["canvas", "fingerprinting", "fingerprint"]),
        e(.privacy, "Vary text measurements", section: "Fingerprinting", ["measuretext", "fingerprinting", "fingerprint"]),
        e(.privacy, "Vary element sizes", section: "Fingerprinting", ["client rects", "fingerprinting", "fingerprint"]),
        e(.privacy, "Hide your graphics card", section: "Fingerprinting", ["webgl", "gpu", "fingerprinting"]),
        e(.privacy, "Share less about your Mac", section: "Fingerprinting", ["user agent", "fingerprinting", "reduce system info"]),
        e(.privacy, "Send client hints", section: "Fingerprinting", ["client hints", "user agent", "fingerprinting"]),
        e(.privacy, "Always use secure connections", section: "Security", ["https", "https only", "https first", "ssl", "secure"]),
        e(.privacy, "Secure DNS", section: "Security", ["dns", "doh", "dns over https", "cloudflare", "quad9", "nextdns", "1.1.1.1"]),
        e(.privacy, "Certificates", section: "Security", ["certificate", "keychain", "ssl", "root ca", "client certificate"]),
        e(.privacy, "Require public certificate logs", section: "Security", ["certificate transparency", "ct"]),
        e(.privacy, "Spell out international addresses", section: "Security", ["punycode", "idn", "homograph", "phishing"]),
        e(.privacy, "Security keys", section: "Security", ["yubikey", "fido", "u2f", "webauthn", "pin", "fingerprints", "passkey"]),
        e(.privacy, "Clear browsing data", section: "Browsing Data", ["clear history", "delete history", "clear cache", "clear cookies", "erase", "wipe", "remove data"]),
        e(.privacy, "Clear all browsing data when you quit", section: "Browsing Data", ["clear on exit", "forget everything", "delete on quit"]),
        e(.privacy, "Keep history older than three months", section: "Browsing Data", ["old history", "history retention", "expire history"]),

        // Websites
        e(.sites, "Website Data", "Cookies, storage and caches each site keeps on your Mac.", ["site data", "cookies", "storage", "cache", "local storage", "all sites"]),
        e(.sites, "PDFs", ["pdf viewer", "download pdfs", "open pdfs"]),
        e(.sites, "Link Handlers", "Sites that open email and other links, like mailto:.", ["protocol handlers", "mailto", "email links", "gmail"]),
        SettingEntry(page: .sites, title: "Sites can ask to open links", detail: "Email and other links can open in a site you chose.", section: "Link Handlers", terms: ["mailto", "protocol handlers", "email links"], site: "handlers", symbol: HandlersPage.symbol),
        e(.sites, "Protected content", "Lets sites play copy-protected video and music, like Netflix and Spotify.", ["drm", "widevine", "netflix", "spotify", "disney", "hulu", "prime video", "eme"]),
        e(.sites, "Widevine", ["drm", "cdm", "netflix", "spotify", "protected content"]),
        e(.sites, "Remove permissions from unused sites", ["revoke", "safety check", "unused permissions"]),
        e(.sites, "Open pop-ups as tabs", ["popups", "new windows", "windows as tabs"]),
        e(.sites, "Let sites ask before you leave", ["beforeunload", "leave page", "unsaved changes", "are you sure"]),

        // Passwords
        e(.passwords, "Import passwords", section: "Move Passwords", ["csv", "import", "1password", "bitwarden", "lastpass"]),
        e(.passwords, "Export passwords", section: "Move Passwords", ["csv", "export", "backup"]),
        e(.passwords, "Offer to save passwords", section: "Options", ["save passwords", "password manager", "remember passwords"]),
        e(.passwords, "Sign in automatically", section: "Options", ["auto sign in", "autologin"]),
        e(.passwords, "Passkeys", section: "Options", ["passkey", "webauthn", "icloud keychain"]),
        e(.passwords, "Checkup", section: "Checkup", ["weak passwords", "reused passwords", "compromised", "leaked", "security check"]),
        e(.passwords, "Never Saved", section: "Never Saved", ["never save", "blocked sites", "exceptions"]),

        // Autofill
        e(.autofill, "Fill in addresses", section: "Addresses", ["address", "shipping", "phone", "email", "forms", "autofill"]),
        e(.autofill, "Fill in payment methods", section: "Payment Methods", ["credit card", "cards", "payment", "autofill", "remember cards", "save cards"]),
        e(.autofill, "Ask for Touch ID before filling a card", section: "Payment Methods", ["touch id", "biometric", "reauth"]),
        e(.autofill, "Save security codes", section: "Payment Methods", ["cvc", "cvv"]),
        e(.autofill, "Let sites check for saved cards", section: "Payment Methods", ["payment request", "can make payment"]),

        // Library
        e(.history, "Clear browsing data", ["clear history", "delete history", "clear cache", "clear cookies"]),
        e(.bookmarks, "Export bookmarks", ["html", "backup", "save bookmarks"]),
        e(.downloads, "Show downloads as they finish", ["download bubble", "download popup"]),
        e(.downloads, "Clear the list", ["clear downloads", "remove downloads"]),

        // Extensions
        e(.extensions, "Installed", "Turn extensions on or off, or remove them.", section: "Installed", ["add-ons", "plugins", "manage extensions", "remove extension", "turn off extension"]),
        e(.extensions, "Get extensions", "Add to Stead from the Chrome Web Store.", ["web store", "chrome web store", "install extension", "add-ons"]),
        e(.extensions, "Updates", ["update extensions", "check for updates"]),
        e(.extensions, "Keyboard shortcuts", ["hotkeys", "commands", "extension shortcuts"]),
        e(.extensions, "Extensions from other sites", section: "Developer", ["crx", "off store", "sideload"]),
        e(.extensions, "Developer mode", section: "Developer", ["developer", "dev mode"]),
        e(.extensions, "Load an unpacked extension", section: "Developer", ["unpacked", "load folder", "manifest"]),

        // System
        e(.system, "Memory Saver", section: "Performance", ["memory", "ram", "tab discarding", "sleeping tabs", "performance", "inactive tabs"]),
        e(.system, "Free memory", "How soon Memory Saver puts tabs you aren’t using to sleep.", section: "Performance", ["memory saver level", "aggressive", "tab sleep", "discard"]),
        e(.system, "Keep a Site Active", section: "Performance", ["exceptions", "never sleep", "always active"]),
        e(.system, "Energy Saver", section: "Performance", ["battery", "power", "low power", "performance"]),
        e(.system, "Use graphics acceleration", section: "System", ["hardware acceleration", "gpu", "graphics"]),
        e(.system, "Keep running in the background", section: "System", ["background apps", "run in background", "continue running"]),
        e(.system, "Proxy", section: "System", ["proxy", "network", "vpn", "socks", "pac"]),
        e(.system, "Restore default settings", section: "Reset", ["reset", "factory reset", "defaults", "reset settings"]),

        // About
        e(.about, "Version", ["about", "build", "chromium version", "update"]),
        e(.about, "Open-source licenses", ["credits", "licenses", "open source"]),
        e(.about, "Experiments", "Unfinished Chromium features, for testing. Some break things.", ["chrome flags", "about flags", "experimental"]),
    ]
}

/// The host in a content-settings pattern like "[*.]example.com:443".
enum SitePattern {
    static func host(_ pattern: String) -> String {
        var text = pattern
        for prefix in ["https://", "http://", "[*.]"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if let colon = text.firstIndex(of: ":") { text = String(text[..<colon]) }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        return text == "*" ? "" : text
    }
}

/// Finds settings by what someone types: a title, a word in its explanation,
/// or what else it goes by. Every word typed has to be explained.
enum SettingsSearch {
    struct Result: Identifiable {
        let entry: SettingEntry
        let score: Int
        /// Another name it goes by that the search found, when its title
        /// doesn't show why it's here.
        var term: String? = nil
        var id: String { entry.id }
    }

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static let endings: Set<String> = ["s", "es", "ing", "ed", "er", "ers"]

    private static let ignored: Set<String> = [
        "a", "an", "the", "to", "my", "please", "how", "do", "i", "change", "set", "turn", "on", "off",
        "where", "is", "in", "of", "for", "settings", "setting",
        // Asked as a question or a wish: "stop sites tracking me".
        "stop", "me", "make", "are", "can", "want", "disable", "enable", "allow", "access", "what",
        "does", "get", "use", "with", "from", "be", "it", "and", "or", "sites", "site", "websites",
        "website", "browser", "stead", "chrome", "every", "all", "any", "when", "why", "should",
        "show", "see", "view", "find", "manage", "edit",
    ]

    /// Settings, then the things you have: extensions by name.
    @MainActor
    static func entries(_ state: Snapshot, experiments: [ExperimentsPage.Experiment] = []) -> [SettingEntry] {
        let extensions = state.extensions.map { item in
            SettingEntry(
                page: .extensions, title: item.name, detail: item.description.isEmpty ? nil : item.description,
                section: "Installed", terms: ["extension"], symbol: "puzzlepiece.extension.fill", sheet: item.id,
                image: .file(item.icon))
        }
        let passwords = state.passwords.map { item in
            SettingEntry(
                page: .passwords, title: item.site, detail: item.username.isEmpty ? nil : item.username,
                section: "Saved", terms: ["password", "login", item.username], symbol: "key.fill",
                sheet: "password:\(item.id)", image: .favicon(nil, host: item.site))
        }
        let engines = state.engines.map { engine in
            SettingEntry(
                page: .search, title: engine.name, detail: engine.keyword.isEmpty ? nil : "Shortcut: \(engine.keyword)",
                section: engine.active ? "Search Engines" : "Turned off", terms: ["search engine", engine.keyword],
                symbol: "magnifyingglass",
                image: .favicon(engine.icon, host: URL(string: engine.url)?.host() ?? engine.name))
        }
        // Every site with a permission of its own: its page lists them all.
        var hosts: [String] = []
        for site in state.sites {
            for exception in site.exceptions {
                let host = OriginPage.display("https://" + SitePattern.host(exception.pattern))
                if !host.isEmpty, !hosts.contains(host) { hosts.append(host) }
            }
        }
        let sites = hosts.map { host in
            SettingEntry(
                page: .sites, title: host, detail: "What this site may do, and the data it keeps.",
                section: "Sites", terms: ["site", "permissions"], site: "origin:https://\(host)",
                symbol: "globe", image: .favicon(nil, host: host))
        }
        // Opening one shows it alone on Experiments.
        let flags = experiments.map { item in
            SettingEntry(
                page: .experiments, title: item.title, detail: item.detail.isEmpty ? nil : item.detail,
                terms: [item.id.replacingOccurrences(of: "-", with: " ")], symbol: "flask.fill",
                sheet: item.id)
        }
        return SettingEntry.all + extensions + passwords + engines + sites + flags
    }

    static func search(_ query: String, in entries: [SettingEntry] = SettingEntry.all) -> [Result] {
        let query = normalized(query)
        guard !query.isEmpty else { return [] }
        let core = query.split(separator: " ").filter { !ignored.contains(String($0)) }.joined(separator: " ")
        var results: [Result] = []
        for entry in entries {
            // A setting beats the page that holds it, for the same words.
            // unless the page is what was typed.
            let experiment = entry.page == .experiments && !entry.isPage
            var score = Self.score(entry, query: query)
            // "allow camera" is a search for Camera. Only its name, said
            // exactly, counts in full. Experiments go by what was typed.
            if core != query, !core.isEmpty, !experiment {
                let bare = Self.score(entry, query: core)
                score = max(score, (bare >= 950 ? bare : min(bare, 800)) - 50)
            }
            if entry.isPage && score < 950 { score -= 150 }
            // Experiments come after real settings, and only by name.
            if experiment {
                score = score >= 500 ? score - 400 : 0
            }
            if score > 0 {
                results.append(Result(entry: entry, score: score, term: term(entry, query: core.isEmpty ? query : core)))
            }
        }
        // Stable: ties keep the order pages appear in.
        let ranked = results.enumerated()
            .sorted { $0.element.score == $1.element.score ? $0.offset < $1.offset : $0.element.score > $1.element.score }
            .map(\.element)
        // A handful of experiments at most: there are hundreds.
        var flags = 0
        return ranked.filter { result in
            guard result.entry.page == .experiments, !result.entry.isPage else { return true }
            flags += 1
            return flags <= 3
        }
    }

    /// The first of the entry's other names the query is in, unless the
    /// title already has every word.
    private static func term(_ entry: SettingEntry, query: String) -> String? {
        let title = normalized(entry.title)
        let words = query.split(separator: " ").map(String.init)
        if words.allSatisfy({ word in title.split(separator: " ").contains { $0.hasPrefix(word) } }) {
            return nil
        }
        return entry.terms.first { term in
            let term = normalized(term)
            return term.contains(query) || words.allSatisfy { term.contains($0) }
        }
    }

    /// Every word a setting can be found by.
    private static let vocabulary: Set<String> = Set(
        SettingEntry.all.flatMap { entry in
            ([entry.title] + entry.terms).flatMap { normalized($0).split(separator: " ").map(String.init) }
        }.filter { $0.count > 2 })

    /// The query with misspelt words swapped for the nearest word settings
    /// use ("cokies" for "cookies"), or nil when nothing needed fixing.
    static func corrected(_ query: String) -> String? {
        let words = normalized(query).split(separator: " ").map(String.init)
        var changed = false
        let fixed = words.map { word -> String in
            guard word.count > 3, !vocabulary.contains(word),
                  !vocabulary.contains(where: { $0.hasPrefix(word) })
            else { return word }
            let limit = word.count > 6 ? 2 : 1
            var best: String?
            var bestDistance = limit + 1
            for candidate in vocabulary.sorted() {
                let d = distance(word, candidate, limit: limit)
                if d < bestDistance {
                    best = candidate
                    bestDistance = d
                }
            }
            guard let best else { return word }
            changed = true
            return best
        }
        return changed ? fixed.joined(separator: " ") : nil
    }

    /// Edit distance, giving up past `limit`.
    private static func distance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > limit { return limit + 1 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            var best = row[0]
            for j in 1...b.count {
                let current = row[j]
                row[j] = a[i - 1] == b[j - 1] ? previous : min(previous, row[j - 1], row[j]) + 1
                // A swap of two letters counts once.
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], current) }
                previous = current
                best = min(best, row[j])
            }
            if best > limit { return limit + 1 }
        }
        return row[b.count]
    }

    private static func score(_ entry: SettingEntry, query: String) -> Int {
        let title = normalized(entry.title)
        let compactQuery = query.replacingOccurrences(of: " ", with: "")
        let compactTitle = title.replacingOccurrences(of: " ", with: "")
        if compactTitle == compactQuery { return 1000 }
        var direct = 0
        // What it's called beats what else it goes by.
        if compactTitle.hasPrefix(compactQuery) { direct = 950 }
        else if title.split(separator: " ").contains(where: { $0.hasPrefix(query) }) { direct = 850 }
        else if compactTitle.contains(compactQuery) && compactQuery.count > 2 { direct = 600 }
        let terms = entry.terms.map(normalized)
        if terms.contains(query) { direct = max(direct, 800) }
        else if terms.contains(where: { $0.hasPrefix(query) }) { direct = max(direct, 650) }
        else if query.count > 2, terms.contains(where: { $0.contains(query) }) { direct = max(direct, 500) }
        if direct > 0 { return direct }

        // Word by word: each word must start a word of the setting, its
        // explanation or where it lives; at least one must be its own.
        let words = query.split(separator: " ").map(String.init).filter { !ignored.contains($0) }
        guard !words.isEmpty else { return 0 }
        let own = ([title] + terms).flatMap { $0.split(separator: " ").map(String.init) }
        let detail = normalized(entry.detail ?? "").split(separator: " ").map(String.init)
        let context = normalized(entry.breadcrumb).split(separator: " ").map(String.init)
        // "tracking" finds "track", "passwords" finds "password".
        func has(_ word: String, _ list: [String]) -> Bool {
            list.contains {
                $0.hasPrefix(word) || ($0.count >= 4 && word.hasPrefix($0)
                    && endings.contains(String(word.dropFirst($0.count))))
            }
        }
        let ownCount = words.filter { has($0, own) }.count
        let detailCount = words.filter { has($0, detail) }.count
        // A longer question may carry one word nothing explains.
        let unexplained = words.filter { !(has($0, own) || has($0, detail) || has($0, context)) }.count
        guard ownCount > 0 || detailCount > 0, unexplained <= (words.count >= 3 ? 1 : 0) else { return 0 }
        return 200 + 200 * ownCount / words.count + 60 * detailCount / words.count - 80 * unexplained
    }
}
