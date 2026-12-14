// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What Stead downloaded, newest first and grouped by day, with progress
/// while it runs.
struct DownloadsPage: View {
    @EnvironmentObject var store: Store
    @State private var filter = ""

    private var shown: [Snapshot.Download] {
        filter.isEmpty ? store.state.downloads
            : store.state.downloads.filter {
                $0.name.localizedCaseInsensitiveContains(filter)
                    || $0.url.localizedCaseInsensitiveContains(filter)
            }
    }

    private var days: [(Date, [Snapshot.Download])] {
        let calendar = Calendar.current
        var order: [Date] = []
        var byDay: [Date: [Snapshot.Download]] = [:]
        for download in shown {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: download.started / 1000))
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(download)
        }
        return order.map { ($0, byDay[$0] ?? []) }
    }

    var body: some View {
        Form {
            Section {
                FilterField(text: $filter, prompt: "Search downloads", takesFocus: true)
                ToggleRow(
                    title: "Show downloads as they finish",
                    detail: "A list drops down from the top of the window with what just came in.",
                    path: \.downloadBubble, key: "download_bubble")
                ActionRow(
                    title: "Clear the list",
                    detail: "Forgets finished downloads. The files stay where they are.",
                    button: "Clear"
                ) { store.command("downloads_clear") }
                .disabled(!store.state.downloads.contains { $0.state != "running" })
            }
            if shown.isEmpty {
                Section {
                    Text(filter.isEmpty ? "Files you download appear here." : "No downloads match “\(filter)”.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
            }
            ForEach(days, id: \.0) { day, rows in
                Section(header: Header(title(for: day))) {
                    ForEach(rows) { download in
                        DownloadRow(download: download)
                    }
                }
            }
        }
    }

    private func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let sameYear = calendar.isDate(day, equalTo: .now, toGranularity: .year)
        return day.formatted(
            sameYear ? .dateTime.weekday(.wide).month(.wide).day()
                : .dateTime.weekday(.wide).month(.wide).day().year())
    }
}

private struct DownloadRow: View {
    @EnvironmentObject var store: Store
    let download: Snapshot.Download

    private var running: Bool { download.state == "running" }
    private var done: Bool { download.state == "done" && !download.removed }
    private var host: String {
        let host = URL(string: download.url)?.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        HStack(spacing: 10) {
            FileIcon(path: download.path, name: download.name, dimmed: !done && !running)
            VStack(alignment: .leading, spacing: 3) {
                Text(download.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(done || running ? .primary : .secondary)
                if download.dangerous {
                    Text("This type of file can harm your Mac. Keep it only if you trust \(host.isEmpty ? "where it came from" : host).")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if running {
                    ProgressView(value: download.total > 0 ? min(download.received / download.total, 1) : nil)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .frame(maxWidth: 260)
                    Text(detail)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            buttons
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if done { store.command("download_open", download.id) } }
        .help(download.url)
        .contextMenu {
            if done {
                Button("Open") { store.command("download_open", download.id) }
                Button("Show in Finder") { store.command("download_show", download.id) }
                Divider()
            }
            Button("Copy Download Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(download.url, forType: .string)
            }
            Button("Remove from List") { store.command("download_remove", download.id) }
        }
    }

    @ViewBuilder private var buttons: some View {
        if download.dangerous {
            Button("Delete") { store.command("download_remove", download.id) }
            Button("Keep") { store.command("download_keep", download.id) }
        } else if running {
            IconButton(
                symbol: download.paused ? "play.circle.fill" : "pause.circle.fill",
                help: download.paused ? "Resume" : "Pause"
            ) { store.command(download.paused ? "download_resume" : "download_pause", download.id) }
            IconButton(symbol: "xmark.circle.fill", help: "Cancel") {
                store.command("download_cancel", download.id)
            }
        } else {
            if download.resumable, download.state != "done" {
                IconButton(symbol: "arrow.clockwise.circle.fill", help: "Try Again") {
                    store.command("download_resume", download.id)
                }
            }
            if done {
                IconButton(symbol: "magnifyingglass.circle.fill", help: "Show in Finder") {
                    store.command("download_show", download.id)
                }
            }
            RemoveButton(help: "Remove from the list") {
                store.command("download_remove", download.id)
            }
        }
    }

    private var detail: String {
        let received = bytes(download.received)
        let total = download.total > 0 ? bytes(download.total) : nil
        switch download.state {
        case "running":
            var parts = [total.map { "\(received) of \($0)" } ?? received]
            if download.paused {
                parts.insert("Paused", at: 0)
            } else if download.speed > 0 {
                parts.append("\(bytes(download.speed))/s")
                if download.total > download.received {
                    let left = (download.total - download.received) / download.speed
                    parts.append(remaining(left))
                }
            }
            return parts.joined(separator: " · ")
        case "done":
            let size = total ?? received
            if download.removed { return ["Moved or deleted", host].filter { !$0.isEmpty }.joined(separator: " · ") }
            return [size, host].filter { !$0.isEmpty }.joined(separator: " · ")
        case "cancelled":
            return ["Cancelled", host].filter { !$0.isEmpty }.joined(separator: " · ")
        default:
            return ["Failed", host].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private func bytes(_ count: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    private func remaining(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = [.hour, .minute, .second]
        return (formatter.string(from: max(seconds, 1)) ?? "") + " left"
    }
}

/// A round, borderless symbol button for a row's trailing actions.
private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The file's own icon once it exists, else its type's.
private struct FileIcon: View {
    let path: String
    let name: String
    var dimmed = false

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: 28, height: 28)
            .opacity(dimmed ? 0.5 : 1)
    }

    private var icon: NSImage {
        if !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        let ext = (name as NSString).pathExtension
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    }
}
