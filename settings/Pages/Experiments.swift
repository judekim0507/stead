// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// Every chrome://flags experiment, searchable, the changed ones first.
/// Changes apply when Stead relaunches; the sidebar offers that.
struct ExperimentsPage: View {
    @EnvironmentObject var store: Store
    @State private var all: [Experiment] = []
    @State private var query = ""
    @State private var applied = ""
    @State private var resetting = false
    /// How many rows show: building hundreds at once stalls the window.
    @State private var limit = Self.page
    private static let page = 40

    struct Experiment: Identifiable, Equatable {
        struct Option: Equatable {
            let name: String
            let label: String
        }
        let id: String
        let title: String
        let detail: String
        /// Chromium marks experiments it's about to remove.
        let expiring: Bool
        let changed: Bool
        /// A switch's state; nil when it has options or takes text.
        let enabled: Bool?
        let options: [Option]
        let selected: Int
        /// Text it takes, like a list of origins; nil when it takes none.
        let text: String?
    }

    var body: some View {
        let shown = filtered
        let changed = shown.filter(\.changed)
        let rest = shown.filter { !$0.changed }
        Form {
            Section {
                FilterField(text: $query, prompt: "Search experiments")
            } footer: {
                Footer("Unfinished Chromium features, for testing. Some break things, and they apply when Stead relaunches.")
            }
            if !changed.isEmpty {
                Section {
                    ForEach(changed) { ExperimentRow(experiment: $0, changed: reload) }
                } header: {
                    HStack {
                        Header("Changed")
                        Spacer()
                        Button("Reset All…") { resetting = true }
                            .controlSize(.small)
                    }
                }
            }
            if !(rest.isEmpty && !changed.isEmpty) { Section {
                if all.isEmpty {
                    Text("Loading…").foregroundStyle(.secondary)
                } else if rest.isEmpty && changed.isEmpty {
                    Text("No experiments match “\(applied)”.").foregroundStyle(.secondary)
                }
                ForEach(rest.prefix(limit)) { ExperimentRow(experiment: $0, changed: reload) }
                if rest.count > limit {
                    HStack {
                        Text("\(rest.count - limit) more")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Show More") { limit += Self.page * 2 }
                    }
                }
            } header: {
                Header(applied.isEmpty ? "All Experiments" : "Results")
            } }
        }
        // Filtering hundreds of rows on every keystroke makes typing lag.
        .task(id: query) {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
            if !Task.isCancelled {
                applied = query
                limit = Self.page
            }
        }
        .onAppear {
            reload()
            presentAsked()
        }
        .onChange(of: store.sheet) { _, _ in presentAsked() }
        .confirmationDialog(
            "Reset every experiment to its default?", isPresented: $resetting
        ) {
            Button("Reset All", role: .destructive) {
                store.request("experiments_reset")
                reload()
            }
        } message: {
            Text("They change back when Stead relaunches.")
        }
    }

    private var filtered: [Experiment] {
        let words = applied.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return all }
        // Matches in the name come before matches only in the description.
        var named: [Experiment] = []
        var described: [Experiment] = []
        for item in all {
            let name = "\(item.title) \(item.id)".lowercased()
            if words.allSatisfy({ name.contains($0) }) {
                named.append(item)
            } else if words.allSatisfy({ name.contains($0) || item.detail.lowercased().contains($0) }) {
                described.append(item)
            }
        }
        return named + described
    }

    /// chrome://flags/#name shows that one.
    private func presentAsked() {
        guard let name = store.sheet, store.page == .experiments else { return }
        store.sheet = nil
        query = name
        applied = name
    }

    private func reload() {
        let list = store.request("experiments").values["experiments"] as? [[String: Any]] ?? []
        all = list.compactMap(Self.experiment)
    }

    static func experiment(_ item: [String: Any]) -> Experiment? {
        guard let id = item["internal_name"] as? String else { return nil }
        let options = (item["options"] as? [[String: Any]] ?? []).map {
            Experiment.Option(
                name: $0["internal_name"] as? String ?? "",
                label: $0["description"] as? String ?? "")
        }
        let selected = (item["options"] as? [[String: Any]] ?? [])
            .firstIndex { $0["selected"] as? Bool ?? false } ?? 0
        let text = item["origin_list_value"] as? String ?? item["string_value"] as? String
        var detail = item["description"] as? String ?? ""
        let expired = "!!! NOTE: THIS FLAG IS EXPIRED AND MAY STOP FUNCTIONING OR BE REMOVED SOON !!!"
        let expiring = detail.hasPrefix(expired)
        if expiring {
            detail = String(detail.dropFirst(expired.count)).trimmingCharacters(in: .whitespaces)
        }
        return Experiment(
            id: id,
            title: item["name"] as? String ?? id,
            detail: detail,
            expiring: expiring,
            changed: !(item["is_default"] as? Bool ?? true),
            enabled: options.isEmpty ? item["enabled"] as? Bool : nil,
            options: options, selected: selected, text: text)
    }
}

private struct ExperimentRow: View {
    @EnvironmentObject var store: Store
    let experiment: ExperimentsPage.Experiment
    let changed: () -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                control
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(experiment.title)
                        if experiment.expiring {
                            Text("Expiring")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.orange.opacity(0.15), in: Capsule())
                                .help("Chromium is about to remove this experiment.")
                        }
                    }
                    Text(experiment.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("#\(experiment.id)")
                        .font(.system(size: 10).monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
            }
            if experiment.text != nil {
                TextField("Origins or value", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit {
                        store.request("experiment_text", ["name": experiment.id, "value": text])
                        changed()
                    }
                    .onAppear { text = experiment.text ?? "" }
            }
        }
    }

    @ViewBuilder
    private var control: some View {
        if !experiment.options.isEmpty {
            Picker("", selection: Binding(
                get: { experiment.selected },
                set: { index in
                    store.request("experiment_set", ["name": experiment.options[index].name, "enabled": true])
                    changed()
                }
            )) {
                ForEach(experiment.options.indices, id: \.self) { index in
                    Text(experiment.options[index].label).tag(index)
                }
            }
            .labelsHidden()
            .fixedSize()
        } else {
            Toggle("", isOn: Binding(
                get: { experiment.enabled ?? false },
                set: { on in
                    store.request("experiment_set", ["name": experiment.id, "enabled": on])
                    changed()
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
        }
    }
}
