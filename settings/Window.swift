// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppKit
import Combine
import SwiftUI

/// A window of its own, as in System Settings: the sidebar runs under the
/// titlebar and the page's title sits level with the window controls.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate,
    NSToolbarItemValidation
{
    static let shared = SettingsWindow()

    static let size = NSSize(width: 720, height: 600)
    static let titlebar: CGFloat = 52

    private var window: NSWindow?
    private var watching: AnyCancellable?

    func prewarm() {
        if window == nil {
            let w = make()
            w.contentView?.layoutSubtreeIfNeeded()
            window = w
        }
    }

    func show() {
        let window = self.window ?? make()
        self.window = window
        window.contentView?.layoutSubtreeIfNeeded()
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        NSApp.activate()
    }

    /// The window, for sheets.
    var current: NSWindow? { window }

    func close() {
        window?.close()
    }

    /// The page's name is the window's title, for the Window menu.
    func retitle(_ title: String) {
        window?.title = title
    }

    private func make() -> NSWindow {
        let window = KeyWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        // A unified toolbar gives the titlebar its full height, so the window
        // controls line up with the page title. It holds only Back and
        // Forward, at the trailing end: AppKit's own pill of glass.
        let toolbar = NSToolbar(identifier: "dev.stead.settings")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 640, height: 460)
        window.contentViewController = NSHostingController(
            rootView: SettingsView().environmentObject(Store.shared))
        window.setContentSize(Self.size)
        window.delegate = self
        // The hosted view titles it as it appears, before `window` is set.
        window.title = Store.shared.page.title
        if !window.setFrameUsingName("SteadSettings") {
            window.center()
        }
        window.setFrameAutosaveName("SteadSettings")
        return window
    }

    // MARK: Back and Forward

    private static let navigation = NSToolbarItem.Identifier("dev.stead.settings.navigation")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.navigation]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.navigation]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard identifier == Self.navigation else { return nil }
        let back = arrow("chevron.left", "Back", #selector(goBack))
        let forward = arrow("chevron.right", "Forward", #selector(goForward))
        let group = NSToolbarItemGroup(itemIdentifier: identifier)
        group.subitems = [back, forward]
        group.label = "Back/Forward"
        // AppKit asks validateToolbarItem; a step either way asks again.
        let store = Store.shared
        watching = store.$back.combineLatest(store.$forward)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.window?.toolbar?.validateVisibleItems() }
        return group
    }

    private func arrow(_ symbol: String, _ label: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: .init("dev.stead.settings." + label))
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.label = label
        item.toolTip = label
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        return switch item.action {
        case #selector(goBack): !Store.shared.back.isEmpty
        case #selector(goForward): !Store.shared.forward.isEmpty
        default: true
        }
    }

    @objc private func goBack() { Store.shared.goBack() }
    @objc private func goForward() { Store.shared.goForward() }

    func windowDidBecomeKey(_ notification: Notification) {
        // Values can change behind the window, such as the default browser.
        Store.shared.command("activated")
    }

    func windowWillClose(_ notification: Notification) {
        Store.shared.command("closed")
    }
}

/// ⌘W closes Settings even where the app's menu maps it to Close Tab.
private final class KeyWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        // Back and Forward, as in Finder and System Settings.
        if flags == .command, event.charactersIgnoringModifiers == "[" {
            Store.shared.goBack()
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers == "]" {
            Store.shared.goForward()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
