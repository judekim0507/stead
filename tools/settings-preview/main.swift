// Shows libstead_settings.dylib with sample state, outside Chromium, to
// iterate on its design: tools/settings-preview.sh. Actions are logged and
// applied to the sample so the controls respond.
import AppKit
import Foundation

typealias Action = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
typealias Show = @convention(c) (UnsafePointer<CChar>?, Action?, UnsafeMutableRawPointer?) -> Void
typealias Update = @convention(c) (UnsafePointer<CChar>?) -> Void

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "target/release/libstead_settings.dylib"
guard let handle = dlopen(path, RTLD_NOW) else { fatalError(String(cString: dlerror())) }
let show = unsafeBitCast(dlsym(handle, "stead_settings_show_v1"), to: Show.self)
let update = unsafeBitCast(dlsym(handle, "stead_settings_update_v1"), to: Update.self)
typealias Event = @convention(c) (UnsafePointer<CChar>?) -> Void
let event = unsafeBitCast(dlsym(handle, "stead_settings_event_v1"), to: Event.self)

/// About as many as chrome://flags lists, to feel the Experiments page's weight.
let experiments: [[String: Any]] = (0..<600).map { i in
    var item: [String: Any] = [
        "internal_name": "sample-experiment-\(i)", "name": "Sample experiment \(i)",
        "description": "Does something unfinished to page number \(i), for testing. Some break things.",
        "is_default": i % 97 != 0,
    ]
    if i % 3 == 0 {
        item["options"] = [["internal_name": "sample-experiment-\(i)@0", "description": "Default", "selected": true],
                           ["internal_name": "sample-experiment-\(i)@1", "description": "Enabled", "selected": false],
                           ["internal_name": "sample-experiment-\(i)@2", "description": "Disabled", "selected": false]]
    } else {
        item["enabled"] = i % 97 == 0
    }
    return item
}

/// Three days of visits, newest first, for the History page.
let sampleHistory: [[String: Any]] = {
    let sites = [("github.com", "GitHub"), ("en.wikipedia.org", "Wikipedia"), ("www.youtube.com", "YouTube"),
                 ("news.ycombinator.com", "Hacker News"), ("developer.apple.com", "Apple Developer"),
                 ("www.figma.com", "Figma"), ("docs.rs", "Docs.rs"), ("www.reddit.com", "Reddit")]
    let now = Date().timeIntervalSince1970 * 1000
    return (0..<150).map { i in
        let (host, name) = sites[(i * 7) % sites.count]
        return ["url": "https://\(host)/page/\(i)", "title": "\(name): sample page \(i)",
                "time": now - Double(i) * 29 * 60 * 1000]
    }
}()

var state: [String: Any] = [
    "profile": ["name": "Personal", "avatar": -1, "avatar_png": ""],
    "profiles": [["path": "/p/Default", "name": "Personal", "avatar_png": "", "current": true],
                 ["path": "/p/Profile 1", "name": "Work", "avatar_png": "", "current": false],
                 ["path": "/p/Profile 2", "name": "School", "avatar_png": "", "current": false]],
    "spaces": [["id": "a", "name": "Personal", "color": "gray", "profile": "/p/Default"],
               ["id": "b", "name": "Work", "color": "blue", "profile": "/p/Default"],
               ["id": "c", "name": "Reading", "color": "green", "profile": "/p/Default"],
               ["id": "d", "name": "School", "color": "red", "profile": "/p/Profile 2"],
               ["id": "e", "name": "Clients", "color": "orange", "profile": "/p/Profile 1"]],
    "version": "159.0.7728.51",
    "default_browser": "no",
    "startup": "restore",
    "download_dir": NSHomeDirectory() + "/Downloads",
    "ask_download": false,
    "engine": "2",
    "suggest": true, "block_third_party_cookies": true, "https_first": false, "dnt": false,
    "block_popups": true, "notifications": true, "save_passwords": true, "autosignin": true,
    "autofill_addresses": true, "autofill_cards": false, "zoom": 100, "font_size": 16,
]

func json() -> String {
    String(data: try! JSONSerialization.data(withJSONObject: state), encoding: .utf8)!
}

let action: Action = { _, message in
    guard let message else { return }
    let text = String(cString: message)
    print("action:", text)
    guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
    if let key = object["set"] as? String { state[key] = object["value"] }
    if object["command"] as? String == "make_default" { state["default_browser"] = "yes" }
    if object["command"] as? String == "profile_view", let path = object["value"] as? String {
        var list = state["profiles"] as! [[String: Any]]
        for i in list.indices { list[i]["current"] = list[i]["path"] as? String == path }
        state["profiles"] = list
        let name = list.first { $0["path"] as? String == path }?["name"] ?? ""
        state["profile"] = ["name": name, "avatar": -1, "avatar_png": ""]
        DispatchQueue.main.async {
            json().withCString { update($0) }
            let shown = String(data: try! JSONSerialization.data(withJSONObject: ["event": "profile_shown", "path": path]), encoding: .utf8)!
            shown.withCString { event($0) }
        }
        return
    }
    if object["command"] as? String == "history_query", let value = object["value"] as? [String: Any] {
        let text = (value["text"] as? String ?? "").lowercased()
        let before = value["before"] as? Double ?? .infinity
        let matching = sampleHistory.filter {
            ($0["time"] as! Double) < before
                && (text.isEmpty || ($0["title"] as! String).lowercased().contains(text)
                    || ($0["url"] as! String).contains(text))
        }
        let page = Array(matching.prefix(50))
        let reply: [String: Any] = ["event": "history", "text": value["text"] as? String ?? "",
                                    "append": before.isFinite, "more": matching.count > 50, "entries": page]
        let text2 = String(data: try! JSONSerialization.data(withJSONObject: reply), encoding: .utf8)!
        DispatchQueue.main.async { text2.withCString { event($0) } }
        return
    }
    if object["command"] as? String == "profile_delete", let path = object["value"] as? String {
        var list = state["spaces"] as! [[String: Any]]
        list.removeAll { $0["profile"] as? String == path }
        state["spaces"] = list
        DispatchQueue.main.async { json().withCString { update($0) } }
    }
    if let command = object["command"] as? String, command.hasPrefix("space_"),
       let value = object["value"] as? [String: Any] {
        var list = state["spaces"] as! [[String: Any]]
        switch command {
        case "space_update":
            if let i = list.firstIndex(where: { $0["id"] as? String == value["id"] as? String }) {
                if let name = value["name"] { list[i]["name"] = name }
                if let color = value["color"] { list[i]["color"] = color }
            }
        case "space_add":
            let share = value["share"] as? String ?? ""
            list.append(["id": UUID().uuidString.lowercased(), "name": value["name"] ?? "",
                         "color": value["color"] ?? "", "profile": share.isEmpty ? "/p/New" : share])
        case "space_remove":
            list.removeAll { $0["id"] as? String == value["id"] as? String }
        case "space_move":
            if let i = list.firstIndex(where: { $0["id"] as? String == value["id"] as? String }),
               let index = value["index"] as? Int {
                let space = list.remove(at: i)
                list.insert(space, at: max(0, min(index, list.count)))
            }
        default: break
        }
        state["spaces"] = list
        DispatchQueue.main.async { json().withCString { update($0) } }
    }
    // Requests wait for their reply before the call returns.
    if let id = object["id"] as? Int {
        var reply: [String: Any] = ["reply": id, "ok": true]
        if object["command"] as? String == "experiments" { reply["experiments"] = experiments }
        let text = String(data: try! JSONSerialization.data(withJSONObject: reply), encoding: .utf8)!
        text.withCString { event($0) }
        return
    }
    json().withCString { update($0) }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
DispatchQueue.main.async {
    json().withCString { show($0, action, nil) }
}
app.run()
