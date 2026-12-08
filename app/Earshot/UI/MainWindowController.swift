import AppKit
import SwiftUI

/// The main window, owned by AppKit so the status item can show and hide it at any time
/// (a SwiftUI `Window` scene can only be reopened from inside a SwiftUI view).
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    var isFrontmost: Bool { window?.isVisible == true && window?.isKeyWindow == true && NSApp.isActive }

    func toggle() { isFrontmost ? hide() : show() }

    func show() {
        let window = self.window ?? make()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func hide() { window?.orderOut(nil) }

    /// Closing hides the window, so its state (selection, tab) survives the next click.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    private func make() -> NSWindow {
        let host = NSHostingController(rootView: MainWindow().environment(model))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.title = "earshot"
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 1100, height: 700))
        window.setFrameAutosaveName("earshot.main")
        if !window.setFrameUsingName("earshot.main") { window.center() }
        return window
    }
}

/// Settings in a plain window: `showSettingsWindow:` no longer opens a SwiftUI Settings scene from AppKit.
@MainActor
final class SettingsWindowController {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show() {
        let window = self.window ?? {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView().environment(model)))
            w.title = "Налаштування earshot"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            return w
        }()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
