// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// The pages visited, newest first and grouped by day: searched, opened
/// again or removed. Chromium sends them a page at a time.
struct HistoryPage: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var entries: [Store.HistoryEntry] = []
    @State private var more = false
    @State private var loading = true
    @State private var clearing = false
    @State private var hovered: String?
    /// The query the rows answer, which the field may have moved past.
    @State private var shown = ""

    private var days: [(Date, [Store.HistoryEntry])] {
        let calendar = Calendar.current
        var order: [Date] = []
        var byDay: [Date: [Store.HistoryEntry]] = [:]
        for entry in entries {
            let day = calendar.startOfDay(for: entry.time)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(entry)
        }
        return order.map { ($0, byDay[$0] ?? []) }
    }

    var body: some View {
        Form {
            Section {
                FilterField(text: $query, prompt: "Search history")
                ActionRow(
                    title: "Clear browsing data",
                    detail: "History, cookies, cached files and more, from a time you choose.",
                    button: "Clear…"
                ) { clearing = true }
            }
            if entries.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        if loading {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(shown.isEmpty ? "Pages you visit appear here." : "No pages match “\(shown)”.")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 12)
                }
            }
            ForEach(days, id: \.0) { day, rows in
                Section(header: Header(title(for: day))) {
                    ForEach(rows) { entry in
                        row(entry)
                            .onAppear {
                                if entry.id == entries.last?.id, more, !loading { loadMore() }
                            }
                    }
                }
            }
            if more {
                Section {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Spacer()
                    }
                }
            }
        }
        .sheet(isPresented: $clearing) {
            ClearData(shown: $clearing)
        }
        .onAppear { search(query) }
        .task(id: query) {
            // Searches as typing pauses.
            if query == shown { return }
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { search(query) }
        }
        .onChange(of: store.history) { _, result in
            guard let result, result.text == query else { return }
            if result.append {
                let have = Set(entries.map(\.id))
                entries += result.entries.filter { !have.contains($0.id) }
            } else {
                entries = result.entries
            }
            shown = result.text
            more = result.more
            loading = false
        }
        .onChange(of: store.historyChanged) { _, _ in search(query) }
    }

    @ViewBuilder private func row(_ entry: Store.HistoryEntry) -> some View {
        let url = URL(string: entry.url)
        let full = url?.host() ?? entry.url
        let host = full.hasPrefix("www.") ? String(full.dropFirst(4)) : full
        HStack(spacing: 10) {
            Favicon(data: entry.icon, host: host)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title.isEmpty ? host : entry.title)
                    .lineLimit(1)
                Text(host)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if hovered == entry.id {
                RemoveButton(help: "Remove from history") { remove(entry) }
            }
            Text(entry.time.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? entry.id : (hovered == entry.id ? nil : hovered) }
        .onTapGesture { store.open(entry.url) }
        .help(entry.url)
        .contextMenu {
            Button("Open") { store.open(entry.url) }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.url, forType: .string)
            }
            Divider()
            Button("Remove from History") { remove(entry) }
            Button("Show More from \(host)") { query = host }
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

    private func search(_ text: String) {
        loading = true
        store.command("history_query", ["text": text])
    }

    private func loadMore() {
        guard let last = entries.last else { return }
        loading = true
        store.command(
            "history_query",
            ["text": query, "before": last.time.timeIntervalSince1970 * 1000])
    }

    private func remove(_ entry: Store.HistoryEntry) {
        withAnimation(.smooth(duration: 0.2)) {
            entries.removeAll { $0.id == entry.id }
        }
        store.command(
            "history_remove", [["url": entry.url, "time": entry.time.timeIntervalSince1970 * 1000]])
    }
}

/// A site's icon from Chromium, or its initial when it has none.
struct Favicon: View {
    let data: Data?
    let host: String

    var body: some View {
        if let data, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
                .frame(width: 24, height: 24)
        } else {
            Monogram(site: host, size: 24)
        }
    }
}
