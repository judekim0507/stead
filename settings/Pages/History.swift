// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// The pages visited, newest first and grouped by day: searched, opened
/// again or removed. Chromium sends them a page at a time.
///
/// A list like Finder's: a click selects a row, Shift-click selects up to
/// it and Command-click adds or takes one away; the arrow keys move, ⌘A
/// takes every row shown, Delete removes what's selected and a double-click
/// or Return opens it.
struct HistoryPage: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var entries: [Store.HistoryEntry] = []
    @State private var more = false
    @State private var loading = true
    @State private var clearing = false
    @State private var selection = Set<String>()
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

    /// The selected rows, in the list's order.
    private var selected: [Store.HistoryEntry] {
        entries.filter { selection.contains($0.id) }
    }

    var body: some View {
        List(selection: $selection) {
            if entries.isEmpty {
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
                .padding(.vertical, 24)
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
            ForEach(days, id: \.0) { day, rows in
                Section {
                    ForEach(rows) { entry in
                        HistoryRow(entry: entry, selected: selection.contains(entry.id)) {
                            remove([entry])
                        }
                        .tag(entry.id)
                        .onAppear {
                            if entry.id == entries.last?.id, more, !loading { loadMore() }
                        }
                    }
                } header: {
                    DayHeader(title: title(for: day)) {
                        selection = Set(rows.map(\.id))
                    }
                }
            }
            if more {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Spacer()
                }
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .contentMargins(.horizontal, 12, for: .scrollContent)
        .contextMenu(forSelectionType: String.self) { ids in
            menu(for: entries.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            for entry in entries where ids.contains(entry.id) { store.open(entry.url) }
        }
        .onDeleteCommand { remove(selected) }
        .onExitCommand { selection = [] }
        // Above the list, not in it: a field in a table row draws the
        // editor's dark ground over its own while typing.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                FilterField(text: $query, prompt: "Search history", takesFocus: true)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                Button("Clear Browsing Data…") { clearing = true }
                    .help("History, cookies, cached files and more, from a time you choose.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selection.isEmpty {
                SelectionBar(
                    count: selection.count,
                    open: { for entry in selected { store.open(entry.url) } },
                    remove: { remove(selected) },
                    done: { selection = [] })
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.22), value: selection.isEmpty)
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
                // A new search keeps only the selected rows it still shows.
                selection.formIntersection(entries.map(\.id))
            }
            shown = result.text
            more = result.more
            loading = false
        }
        .onChange(of: store.historyChanged) { _, _ in search(query) }
    }

    @ViewBuilder private func menu(for picked: [Store.HistoryEntry]) -> some View {
        if picked.count == 1, let entry = picked.first {
            Button("Open") { store.open(entry.url) }
            Button("Copy Link") { copy([entry.url]) }
            Divider()
            Button("Remove from History") { remove(picked) }
            let host = HistoryRow.host(of: entry)
            Button("Show More from \(host)") { query = host }
        } else if !picked.isEmpty {
            Button("Open \(picked.count) Pages") {
                for entry in picked { store.open(entry.url) }
            }
            Button("Copy \(picked.count) Links") { copy(picked.map(\.url)) }
            Divider()
            Button("Remove \(picked.count) Pages from History") { remove(picked) }
        }
    }

    private func copy(_ urls: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.joined(separator: "\n"), forType: .string)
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

    /// Takes the rows away at once and tells Chromium. The selection moves
    /// to the row after them, so Delete can go on down the list.
    private func remove(_ rows: [Store.HistoryEntry]) {
        guard !rows.isEmpty else { return }
        let gone = Set(rows.map(\.id))
        let wasSelected = !selection.isDisjoint(with: gone)
        let last = entries.lastIndex { gone.contains($0.id) } ?? 0
        let next = entries[last...].first { !gone.contains($0.id) }
            ?? entries[..<last].last { !gone.contains($0.id) }
        withAnimation(.smooth(duration: 0.2)) {
            entries.removeAll { gone.contains($0.id) }
        }
        selection.subtract(gone)
        if wasSelected, selection.isEmpty, let next { selection = [next.id] }
        store.command(
            "history_remove",
            rows.map { ["url": $0.url, "time": $0.time.timeIntervalSince1970 * 1000] })
    }
}

/// One visit: the page's icon, title and site, and when.
private struct HistoryRow: View {
    let entry: Store.HistoryEntry
    let selected: Bool
    let remove: () -> Void
    @State private var hovered = false

    static func host(of entry: Store.HistoryEntry) -> String {
        let full = URL(string: entry.url)?.host() ?? entry.url
        return full.hasPrefix("www.") ? String(full.dropFirst(4)) : full
    }

    var body: some View {
        let host = Self.host(of: entry)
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
            // The selection's bar removes selected rows.
            if hovered, !selected {
                RemoveButton(help: "Remove from history", action: remove)
            }
            Text(entry.time.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(entry.url)
    }
}

/// A day's heading, which can select its rows.
private struct DayHeader: View {
    let title: String
    let selectAll: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Select", action: selectAll)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tint)
                .opacity(hovered ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

/// What can be done with the selected rows, floating over the list.
private struct SelectionBar: View {
    let count: Int
    let open: () -> Void
    let remove: () -> Void
    let done: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text("\(count) selected")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .contentTransition(.numericText())
                .fixedSize()
            bar("Open", "arrow.up.right.square", action: open)
            bar("Delete", "trash", role: .destructive, action: remove)
            bar("Done", "xmark", action: done)
                .help("Clear the selection (Esc)")
        }
        .padding(4)
        .glassCapsule()
        .animation(.smooth(duration: 0.2), value: count)
    }

    private func bar(_ title: String, _ symbol: String, role: ButtonRole? = nil,
                     action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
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
