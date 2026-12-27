import AppKit
import SwiftUI
import Combine

@main
final class DeskWiperApp: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?

    private let settings = AppSettings()
    private lazy var engine = WiperEngine(settings: settings)
    private var cancellables = Set<AnyCancellable>()

    static func main() {
        let app = NSApplication.shared
        let delegate = DeskWiperApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()
        observeMenuBarBadge()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        button.image = createMenuBarIcon()
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "DeskWiper — 左键打开面板，右键直接刮一下"
        updateStatusBarTitle()
    }

    private func setupPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let rootView = PopoverView(
            settings: settings,
            engine: engine,
            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
            onQuit: { NSApp.terminate(nil) }
        )
        popover.contentViewController = NSHostingController(rootView: rootView)
    }

    private func observeMenuBarBadge() {
        settings.$gear.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusBarTitle() }
        }.store(in: &cancellables)
    }

    private func updateStatusBarTitle() {
        guard let button = statusItem.button else { return }
        if settings.gear == .off {
            button.title = ""
        } else {
            button.title = " \(settings.gear.shortLabel)"
            button.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
        }
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        // Right click or Option-click triggers instant manual wipe!
        if event.type == .rightMouseUp || event.modifierFlags.contains(.option) {
            popover.performClose(nil)
            engine.triggerManualWipe(cycles: 1, withSpray: false)
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            engine.refreshDesktopState()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func openSettingsWindow() {
        popover.performClose(nil)
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(settings: settings, engine: engine))
        let win = NSWindow(contentViewController: hosting)
        win.title = "DeskWiper 偏好设置"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = win
    }

    /// Crisp 18×18 template icon for the macOS menu bar
    private func createMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // Windshield sweep arc
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 9, y: 3.5), radius: 7.5, startAngle: 25, endAngle: 155, clockwise: false)
            arc.lineWidth = 1.3
            arc.lineCapStyle = .round
            NSColor.labelColor.withAlphaComponent(0.45).setStroke()
            arc.stroke()

            // Wiper arm
            let arm = NSBezierPath()
            arm.move(to: NSPoint(x: 9, y: 3.5))
            arm.line(to: NSPoint(x: 14.5, y: 14.2))
            arm.lineWidth = 1.9
            arm.lineCapStyle = .round
            NSColor.labelColor.setStroke()
            arm.stroke()

            // Pivot dot
            let dot = NSBezierPath(ovalIn: NSRect(x: 7.3, y: 1.8, width: 3.4, height: 3.4))
            dot.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
