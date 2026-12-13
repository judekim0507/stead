// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// What a search finds, best first: each setting with where it lives.
/// ↑ and ↓ move through them from the search field; Return opens one.
struct SearchResults: View {
    let query: String
    /// `query` is a fix for a misspelling, not what was typed.
    var corrected = false
    let results: [SettingsSearch.Result]
    @Binding var selected: Int
    let open: (SettingEntry) -> Void
    @State private var shownAt = Date()

    var body: some View {
        Group {
            if results.isEmpty {
                Empty(query: query)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                                ResultRow(
                                    entry: result.entry, term: result.term, query: query,
                                    selected: index == selected,
                                    hover: { inside in
                                        // Rows arriving under a resting pointer don't take it.
                                        if inside, Date().timeIntervalSince(shownAt) > 0.4 { selected = index }
                                    },
                                    open: { open(result.entry) })
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: selected) { _, index in
                        // Centered: an edge would tuck the first row under the title bar.
                        if results.indices.contains(index) { proxy.scrollTo(results[index].id, anchor: .center) }
                    }
                }
            }
        }
        .onChange(of: query, initial: true) { _, _ in shownAt = Date() }
        .titleBar {
            HStack(spacing: 9) {
                Tile(symbol: "magnifyingglass", size: 24)
                Text("Search")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                if corrected, !results.isEmpty {
                    Text("Showing results for “\(query)”")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if !results.isEmpty {
                    Text(results.count == 1 ? "1 result" : "\(results.count) results")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.leading, 22)
            .padding(.trailing, 20)
        }
    }
}

private struct Empty: View {
    let query: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No settings for “\(query)”")
                .font(.system(size: 14, weight: .semibold))
            Text("Try another word, like “cookies”, “dark mode” or “passwords”.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, SettingsWindow.titlebar)
    }
}

private struct ResultRow: View {
    let entry: SettingEntry
    let term: String?
    let query: String
    let selected: Bool
    let hover: (Bool) -> Void
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 11) {
                Group {
                    switch entry.image {
                    case .favicon(let data, let host):
                        Favicon(data: data, host: host)
                    case .file(let path):
                        if let image = NSImage(contentsOfFile: path) {
                            Image(nsImage: image).resizable().interpolation(.high).frame(width: 24, height: 24)
                        } else {
                            Tile(symbol: entry.symbol ?? entry.page.symbol, size: 28)
                        }
                    case nil:
                        Tile(symbol: entry.symbol ?? entry.page.symbol, size: 28)
                    }
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.marked(entry.title, query: query))
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Text(entry.breadcrumb)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let detail = entry.detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(entry.isNote ? .secondary : .tertiary)
                            .lineLimit(entry.isNote ? 3 : 1)
                            .fixedSize(horizontal: false, vertical: entry.isNote)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 8)
                if let term, !entry.isPage {
                    Text(term)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .lineLimit(1)
                        .fixedSize()
                }
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(selected && !entry.isNote ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.2) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover(perform: hover)
        .accessibilityLabel("\(entry.title), \(entry.breadcrumb)")
        .accessibilityHint(entry.detail ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The title with the words typed in bold, where they start a word.
    static func marked(_ title: String, query: String) -> AttributedString {
        var text = AttributedString(title)
        let words = SettingsSearch.normalized(query).split(separator: " ").map(String.init)
        for word in words where !word.isEmpty {
            var from = title.startIndex
            while let range = title.range(
                of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<title.endIndex)
            {
                let starts = range.lowerBound == title.startIndex
                    || !title[title.index(before: range.lowerBound)].isLetter
                if starts, let marked = Range(range, in: text) {
                    text[marked].font = .system(size: 13, weight: .semibold)
                }
                from = range.upperBound
            }
        }
        return text
    }
}
