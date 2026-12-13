// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Reads bookmarks and history from Chromium-based browsers (Chrome, Arc,
// Brave...), which Chromium's own importer doesn't know. Stead gets what was
// read through "import_bookmarks" and "import_history".

import AppKit
import Foundation
import SQLite3

/// A Chromium-based browser whose data is on this Mac.
struct ChromiumBrowser: Identifiable, Hashable {
    let name: String
    /// Under ~/Library/Application Support.
    let folder: String
    let bundle: String

    var id: String { folder }

    static let known: [ChromiumBrowser] = [
        .init(name: "Google Chrome", folder: "Google/Chrome", bundle: "com.google.Chrome"),
        .init(name: "Arc", folder: "Arc/User Data", bundle: "company.thebrowser.Browser"),
        .init(name: "Dia", folder: "Dia/User Data", bundle: "company.thebrowser.dia"),
        .init(name: "Brave", folder: "BraveSoftware/Brave-Browser", bundle: "com.brave.Browser"),
        .init(name: "Microsoft Edge", folder: "Microsoft Edge", bundle: "com.microsoft.edgemac"),
        .init(name: "Vivaldi", folder: "Vivaldi", bundle: "com.vivaldi.Vivaldi"),
        .init(name: "Opera", folder: "com.operasoftware.Opera", bundle: "com.operasoftware.Opera"),
        .init(name: "Helium", folder: "net.imput.helium", bundle: "net.imput.helium"),
        .init(name: "Comet", folder: "Comet", bundle: "ai.perplexity.comet"),
        .init(name: "Thorium", folder: "Thorium", bundle: "org.chromium.Thorium"),
        .init(name: "Chromium", folder: "Chromium", bundle: "org.chromium.Chromium"),
        .init(name: "Google Chrome Beta", folder: "Google/Chrome Beta", bundle: "com.google.Chrome.beta"),
        .init(name: "Google Chrome Canary", folder: "Google/Chrome Canary", bundle: "com.google.Chrome.canary"),
    ]

    var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
            .appendingPathComponent(folder)
    }

    /// The app's icon, when it is installed.
    var icon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Browsers with a data folder here. Only the folder is looked at: macOS
    /// may ask before Stead reads what is in it, so that waits for a choice.
    static func installed() -> [ChromiumBrowser] {
        let own = ProcessInfo.processInfo.arguments
            .first { $0.hasPrefix("--user-data-dir=") }
            .map { URL(fileURLWithPath: String($0.dropFirst("--user-data-dir=".count))).standardized.path }
        return known.filter { browser in
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: browser.root.path, isDirectory: &folder)
                && folder.boolValue
                && browser.root.standardized.path != own
                && (browser.icon != nil || browser.bundle == "org.chromium.Chromium")
        }
    }
}

/// One profile of a Chromium-based browser.
struct ChromiumProfile: Identifiable, Hashable {
    let directory: String
    let name: String
    var id: String { directory }
}

enum ImportError: LocalizedError {
    case unreadable(String)
    /// macOS keeps the browser's folder from other apps.
    case protected(String)
    case empty(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            "Stead couldn’t read \(name)’s data."
        case .protected(let name):
            "macOS keeps \(name)’s data private. Turn on Full Disk Access for Stead, then quit and reopen Stead."
        case .empty(let name):
            "\(name) has nothing Stead can import."
        }
    }
}

enum ChromiumReader {
    /// Profiles named in "Local State", or the default one.
    static func profiles(_ browser: ChromiumBrowser) throws -> [ChromiumProfile] {
        let fm = FileManager.default
        let state = browser.root.appendingPathComponent("Local State")
        if let data = try? Data(contentsOf: state),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any],
           !cache.isEmpty
        {
            let order = ((json["profile"] as? [String: Any])?["profiles_order"] as? [String]) ?? []
            let found = cache.compactMap { directory, info -> ChromiumProfile? in
                guard fm.fileExists(atPath: browser.root.appendingPathComponent(directory).path)
                else { return nil }
                let name = (info as? [String: Any])?["name"] as? String
                return ChromiumProfile(directory: directory, name: name ?? directory)
            }
            return found.sorted { a, b in
                let ia = order.firstIndex(of: a.directory) ?? Int.max
                let ib = order.firstIndex(of: b.directory) ?? Int.max
                return ia != ib ? ia < ib : a.directory < b.directory
            }
        }
        let fallback = browser.root.appendingPathComponent("Default")
        if fm.isReadableFile(atPath: fallback.appendingPathComponent("Bookmarks").path)
            || fm.isReadableFile(atPath: fallback.appendingPathComponent("History").path)
        {
            return [ChromiumProfile(directory: "Default", name: "Default")]
        }
        do {
            _ = try fm.contentsOfDirectory(atPath: browser.root.path)
        } catch {
            throw denied(error) ? ImportError.protected(browser.name) : ImportError.unreadable(browser.name)
        }
        throw ImportError.empty(browser.name)
    }

    /// Whether macOS refused the read, rather than it failing.
    static func denied(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError { return true }
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return [error, underlying].contains { $0?.domain == NSPOSIXErrorDomain && [1, 13].contains($0?.code) }
    }

    /// Seconds since 1970 from Chromium's microseconds since 1601.
    static func unixTime(_ webkit: Int64) -> Double {
        webkit > 0 ? Double(webkit) / 1_000_000 - 11_644_473_600 : 0
    }

    /// Bookmarks as Stead's "import_bookmarks" takes them: the bar's keep
    /// their place, the rest go in a folder. Only empty folders are sent as
    /// entries; the others come from their bookmarks' paths.
    static func bookmarks(_ browser: ChromiumBrowser, _ profile: ChromiumProfile) throws -> [[String: Any]] {
        let file = browser.root.appendingPathComponent(profile.directory)
            .appendingPathComponent("Bookmarks")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw denied(error) ? ImportError.protected(browser.name) : ImportError.unreadable(browser.name)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any]
        else { throw ImportError.unreadable(browser.name) }

        var entries: [[String: Any]] = []
        func walk(_ node: [String: Any], path: [String], toolbar: Bool) {
            let name = node["name"] as? String ?? ""
            let added = unixTime(Int64(node["date_added"] as? String ?? "") ?? 0)
            switch node["type"] as? String {
            case "url":
                guard let url = node["url"] as? String else { return }
                entries.append([
                    "title": name, "url": url, "path": path, "folder": false,
                    "toolbar": toolbar, "added": added,
                ])
            case "folder":
                let children = node["children"] as? [[String: Any]] ?? []
                if children.isEmpty {
                    entries.append([
                        "title": name, "path": path, "folder": true,
                        "toolbar": toolbar, "added": added,
                    ])
                }
                for child in children {
                    walk(child, path: path + [name], toolbar: toolbar)
                }
            default:
                break
            }
        }
        for (key, toolbar) in [("bookmark_bar", true), ("other", false), ("synced", false)] {
            guard let root = roots[key] as? [String: Any] else { continue }
            for child in root["children"] as? [[String: Any]] ?? [] {
                walk(child, path: [], toolbar: toolbar)
            }
        }
        return entries
    }

    /// The most recent pages in the profile's history. The database is copied
    /// first: the browser may have it open.
    static func history(
        _ browser: ChromiumBrowser, _ profile: ChromiumProfile, limit: Int = 50_000
    ) throws -> [[String: Any]] {
        let fm = FileManager.default
        let source = browser.root.appendingPathComponent(profile.directory)
            .appendingPathComponent("History")
        guard fm.fileExists(atPath: source.path) else { return [] }
        let scratch = fm.temporaryDirectory
            .appendingPathComponent("stead-import-\(UUID().uuidString)")
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        let copy = scratch.appendingPathComponent("History")
        do {
            try fm.copyItem(at: source, to: copy)
        } catch {
            throw denied(error) ? ImportError.protected(browser.name) : ImportError.unreadable(browser.name)
        }
        for suffix in ["-wal", "-journal"] {
            let side = URL(fileURLWithPath: source.path + suffix)
            if fm.fileExists(atPath: side.path) {
                try? fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix))
            }
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw ImportError.unreadable(browser.name)
        }
        defer { sqlite3_close(db) }
        // Stead keeps 90 days of history, like Chromium.
        let since = Int64((Date().timeIntervalSince1970 - 90 * 86_400 + 11_644_473_600) * 1_000_000)
        let sql = """
            SELECT url, title, visit_count, typed_count, last_visit_time FROM urls
            WHERE hidden = 0 AND last_visit_time > \(since)
              AND (url LIKE 'http://%' OR url LIKE 'https://%')
            ORDER BY last_visit_time DESC LIMIT \(limit)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ImportError.unreadable(browser.name)
        }
        defer { sqlite3_finalize(statement) }
        var pages: [[String: Any]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ column: Int32) -> String {
                sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
            }
            pages.append([
                "url": text(0), "title": text(1),
                "visits": Int(sqlite3_column_int(statement, 2)),
                "typed": Int(sqlite3_column_int(statement, 3)),
                "last": unixTime(sqlite3_column_int64(statement, 4)),
            ])
        }
        return pages
    }
}
