// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import SwiftUI

/// A section's icon: a small glass slab with its glyph.
struct Tile: View {
    let symbol: String
    var size: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [Color(white: 0.43), Color(white: 0.25)],
                    startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.32), .white.opacity(0.04)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 0.75)
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 0.5, y: 0.5)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// A row's label with a line of explanation under it.
struct Labelled: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .revealable(title)
    }
}

private struct RevealKey: EnvironmentKey {
    static let defaultValue: Store.Reveal? = nil
}

extension EnvironmentValues {
    /// The row a search result is showing, if any.
    var reveal: Store.Reveal? {
        get { self[RevealKey.self] }
        set { self[RevealKey.self] = newValue }
    }
}

extension View {
    /// Marks the row a search result for `title` scrolls to and lights.
    func revealable(_ title: String) -> some View {
        modifier(Revealable(title: title))
    }
}

/// Lights a row a search led to, then lets it fade: the way System Settings
/// shows where the setting you looked for is.
private struct Revealable: ViewModifier {
    @Environment(\.reveal) private var reveal
    let title: String
    @State private var lit = false
    @State private var anchor = RevealAnchor.Handle()

    func body(content: Content) -> some View {
        // Most rows are never sought: they cost nothing beyond the row.
        let sought = reveal.map { matches($0.key) } ?? false
        content
            .background {
                if sought || lit {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(lit ? 0.3 : 0))
                        .padding(.horizontal, -7)
                        .padding(.vertical, -4)
                        .background(RevealAnchor(handle: anchor))
                }
            }
            .onChange(of: reveal, initial: true) { _, reveal in
                guard let reveal, matches(reveal.key), Store.shared.revealed != reveal.token else { return }
                Store.shared.revealed = reveal.token
                // The page may still be laying out: center once it has.
                DispatchQueue.main.async { anchor.view?.centerInScrollView() }
                lit = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    withAnimation(.easeOut(duration: 0.9)) { lit = false }
                }
            }
    }

    /// "Default browser" finds "Stead is your default browser" too.
    private func matches(_ wanted: String) -> Bool {
        let key = SettingsSearch.normalized(title)
        return key == wanted || (wanted.count > 3 && key.hasSuffix(" " + wanted))
    }
}

/// A plain view behind a row, so AppKit can scroll the row into the middle.
private struct RevealAnchor: NSViewRepresentable {
    final class Handle {
        weak var view: NSView?
    }

    let handle: Handle

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        handle.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        handle.view = view
    }
}

extension NSView {
    /// Scrolls the nearest scroll view so this view sits in its middle.
    func centerInScrollView() {
        guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let frame = convert(bounds, to: document)
        var origin = clip.bounds.origin
        let visible = clip.bounds.height
        origin.y = document.isFlipped
            ? frame.midY - visible / 2
            : frame.midY - visible / 2
        origin.y = max(0, min(origin.y, document.frame.height - visible))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.allowsImplicitAnimation = true
            clip.animator().setBoundsOrigin(origin)
        }
        scroll.reflectScrolledClipView(clip)
    }
}

/// Finds the scroll view a page draws in, to page through it until a row a
/// search asked for has been laid out: long pages make rows only as they
/// come into view.
struct RevealSeeker: NSViewRepresentable {
    let reveal: Store.Reveal?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard let reveal, context.coordinator.token != reveal.token else { return }
        context.coordinator.token = reveal.token
        seek(from: view, token: reveal.token, step: 0)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var token: UUID?
    }

    private func seek(from view: NSView, token: UUID, step: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (step == 0 ? 0.15 : 0.06)) {
            guard Store.shared.revealed != token, step < 40, let scroll = Self.scrollView(near: view) else { return }
            let clip = scroll.contentView
            guard let document = scroll.documentView else { return }
            var origin = clip.bounds.origin
            let end = document.frame.height - clip.bounds.height
            if step == 0 {
                origin.y = 0
            } else {
                guard origin.y < end - 1 else { return }
                origin.y = min(end, origin.y + clip.bounds.height * 0.8)
            }
            clip.setBoundsOrigin(origin)
            scroll.reflectScrolledClipView(clip)
            seek(from: view, token: token, step: step + 1)
        }
    }

    /// The biggest scroll view that overlaps this view, in its window.
    private static func scrollView(near view: NSView) -> NSScrollView? {
        guard let root = view.window?.contentView else { return nil }
        let area = view.convert(view.bounds, to: nil)
        var best: NSScrollView?
        func visit(_ node: NSView) {
            if let scroll = node as? NSScrollView,
               scroll.convert(scroll.bounds, to: nil).intersects(area),
               (scroll.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0)
            {
                best = scroll
            }
            node.subviews.forEach(visit)
        }
        visit(root)
        return best
    }
}

/// A section's title: quieter than the rows it heads.
struct Header: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .revealable(text)
    }
}

/// A section's note under its rows.
struct Footer: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
    }
}

/// A row with a label and one button.
struct ActionRow: View {
    let title: String
    var detail: String? = nil
    let button: String
    let action: () -> Void

    var body: some View {
        LabeledContent {
            Button(button, action: action)
        } label: {
            Labelled(title: title, detail: detail)
        }
    }
}

/// A toggle row onto one boolean in the snapshot.
struct ToggleRow: View {
    @EnvironmentObject var store: Store
    let title: String
    var detail: String? = nil
    let path: WritableKeyPath<Snapshot, Bool>
    let key: String

    var body: some View {
        Toggle(isOn: store.binding(path, key)) {
            Labelled(title: title, detail: detail)
        }
        .accessibilityLabel(title)
    }
}

/// A switch for one of ungoogled-chromium's flags, which apply on relaunch.
struct FlagRow: View {
    @EnvironmentObject var store: Store
    let title: String
    var detail: String? = nil
    let flag: String
    var inverted = false

    var body: some View {
        Toggle(isOn: store.flag(flag, inverted: inverted)) {
            Labelled(title: title, detail: detail)
        }
        .accessibilityLabel(title)
    }
}

/// A trailing button that removes its row.
struct RemoveButton: View {
    var help = "Remove"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .font(.system(size: 14))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A form in a sheet: a title, fields, an error line and Cancel / Done.
struct SheetForm<Fields: View>: View {
    let title: String
    var message: String? = nil
    var confirm = "Done"
    var error: String?
    var canConfirm = true
    let cancel: () -> Void
    let done: () -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                if let message {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            fields()
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirm, action: done)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

/// A labelled text field for a sheet.
struct SheetField: View {
    let label: String
    var prompt = ""
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(label, text: $text, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
        }
    }
}

struct FolderLabel: View {
    let path: String

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
                .frame(width: 16, height: 16)
            Text(FileManager.default.displayName(atPath: path))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(path)
    }
}

/// Asks before something that can't be undone, as a sheet on Settings.
@MainActor
func confirm(
    _ title: String, _ message: String, button: String, icon: NSImage? = nil,
    then action: @escaping () -> Void
) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    if let icon { alert.icon = icon }
    let confirm = alert.addButton(withTitle: button)
    confirm.hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    let done: (NSApplication.ModalResponse) -> Void = { response in
        if response == .alertFirstButtonReturn { action() }
    }
    if var window = SettingsWindow.shared.current {
        // Over an open sheet, AppKit would queue the alert until it closes.
        while let sheet = window.attachedSheet { window = sheet }
        alert.beginSheetModal(for: window, completionHandler: done)
    } else {
        done(alert.runModal())
    }
}

/// Opens a macOS app or settings pane by URL or bundle identifier.
@MainActor
func openSystem(_ target: String) {
    if let url = URL(string: target), url.scheme != nil {
        NSWorkspace.shared.open(url)
    } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) {
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
}

// MARK: - Title bar

extension View {
    /// A page's title bar, which its rows scroll under, blurring more the
    /// further under they go.
    func titleBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(TitleBar(bar: bar()))
    }
}

private struct TitleBar<Bar: View>: ViewModifier {
    let bar: Bar
    /// How far below the bar the blur trails off.
    private let fade: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .modifier(SystemEdgeHidden())
            .safeAreaInset(edge: .top, spacing: 0) {
                bar.frame(height: SettingsWindow.titlebar)
                    .frame(maxWidth: .infinity)
                    .background(alignment: .top) {
                        ProgressiveBlur(solid: SettingsWindow.titlebar - 20, fade: fade + 20)
                            .frame(height: SettingsWindow.titlebar + fade)
                            .allowsHitTesting(false)
                    }
            }
    }
}

/// The system's own hard edge would stack on top of ours.
private struct SystemEdgeHidden: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

/// Blur that is full over `solid` points, then lets go over `fade` more,
/// as one continuous radius: never a step or a seam.
struct ProgressiveBlur: View {
    let solid: CGFloat
    let fade: CGFloat

    var body: some View {
        let total = solid + fade
        ZStack {
            VariableBlur(radius: 14, solid: solid / total)
            // The bar reads as the window's own ground.
            LinearGradient(
                stops: [
                    .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.7), location: 0),
                    .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.45), location: solid / total),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Core Animation's variable blur over what's behind it in this window: full
/// radius down to `solid` (a fraction of its height), then easing to none.
private struct VariableBlur: NSViewRepresentable {
    let radius: CGFloat
    let solid: CGFloat

    func makeNSView(context: Context) -> VariableBlurView {
        VariableBlurView(radius: radius, solid: solid)
    }

    func updateNSView(_ view: VariableBlurView, context: Context) {}
}

final class VariableBlurView: NSView {
    private let backdrop: CALayer?

    init(radius: CGFloat, solid: CGFloat) {
        backdrop = Self.makeBackdrop(radius: radius, solid: solid)
        super.init(frame: .zero)
        wantsLayer = true
        if let backdrop { layer?.addSublayer(backdrop) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop?.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A CABackdropLayer with a "variableBlur" filter, whose mask image says
    /// how strong the blur is where: the one way to blur progressively.
    private static func makeBackdrop(radius: CGFloat, solid: CGFloat) -> CALayer? {
        guard let backdropClass = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
              let made = filterClass.perform(NSSelectorFromString("filterWithType:"), with: "variableBlur"),
              let filter = made.takeUnretainedValue() as? NSObject,
              let mask = maskImage(solid: solid)
        else { return nil }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(mask, forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        let backdrop = backdropClass.init()
        backdrop.filters = [filter]
        return backdrop
    }

    /// Opaque at the top (full blur) to `solid`, then an eased fade to clear.
    private static func maskImage(solid: CGFloat) -> CGImage? {
        let height = 100
        guard let context = CGContext(
            data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return nil }
        for row in 0..<height {
            // Row 0 is the image's bottom.
            let y = 1 - CGFloat(row) / CGFloat(height - 1)
            let t = y <= solid ? 0 : (y - solid) / max(1 - solid, 0.001)
            let alpha = 1 - t * t * (3 - 2 * t)
            context.setFillColor(gray: 0, alpha: alpha)
            context.fill(CGRect(x: 0, y: row, width: 1, height: 1))
        }
        return context.makeImage()
    }
}

extension View {
    /// A pill of Liquid Glass, as a toolbar's controls sit in; a material
    /// before macOS 26.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        }
    }
}
