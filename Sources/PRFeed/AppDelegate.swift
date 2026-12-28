import AppKit
import Observation
import PRFeedCore
import SwiftUI

/// The menu bar icon, its popover and the Settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = FeedModel()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var settings: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = Self.mainMenu()

        let content = NSHostingController(rootView: MenuView(model: model) { [weak self] in self?.showSettings() })
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.behavior = .transient

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        self.item = item
        keepIconCurrent()
    }

    /// Opening the app again, as from Finder, shows what it has.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        if !popover.isShown { togglePopover() }
        return false
    }

    @objc private func togglePopover() {
        guard let button = item?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.checkNow()
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showSettings() {
        popover.performClose(nil)
        let window = settings ?? {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "PR Feed Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 480, height: 560))
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
            return window
        }()
        model.readLoginItem()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - the icon

    private func keepIconCurrent() {
        withObservationTracking {
            setIcon(level: Status(model).level, feedBroken: model.serverProblem != nil)
        } onChange: { [weak self] in
            Task { @MainActor in self?.keepIconCurrent() }
        }
    }

    /// The pull request symbol: faded while off, a warning when something
    /// needs attention.
    private func setIcon(level: Status.Level, feedBroken: Bool) {
        let needsAttention = level != .off && (level == .warning || feedBroken)
        let says = level == .off ? "PR Feed, off" : needsAttention ? "PR Feed, needs attention" : "PR Feed"
        let image = NSImage(systemSymbolName: needsAttention ? "exclamationmark.triangle" : "arrow.triangle.pull",
                            accessibilityDescription: says)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        item?.button?.image = image
        item?.button?.appearsDisabled = level == .off
        item?.button?.toolTip = says
        item?.button?.setAccessibilityLabel(says)
    }

    /// Never seen, since the app has no menu bar of its own, but ⌘C, ⌘W and
    /// ⌘Q are found through it.
    private static func mainMenu() -> NSMenu {
        func submenu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = menu
            return item
        }
        let menu = NSMenu()
        menu.addItem(submenu("PR Feed", [("Quit PR Feed", #selector(NSApplication.terminate), "q")]))
        menu.addItem(submenu("Edit", [("Copy", #selector(NSText.copy), "c"), ("Select All", #selector(NSText.selectAll), "a")]))
        menu.addItem(submenu("Window", [("Close", #selector(NSWindow.performClose), "w")]))
        return menu
    }
}
