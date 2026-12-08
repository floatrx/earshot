import AppKit
import SwiftUI

/// The main window, owned by AppKit so the status item can show and hide it at any time
/// (a SwiftUI `Window` scene can only be reopened from inside a SwiftUI view).
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
        model.settings.onDockIconChange = { [weak self] in self?.applyDockIcon() }
        applyDockIcon()
    }

    /// Dock icon (with ⌘-Tab and the app menu) or menu bar only, per Settings and the window state.
    func applyDockIcon() {
        let show = model.settings.dockIcon.showsIcon(windowVisible: window?.isVisible == true)
        NSApp.setActivationPolicy(show ? .regular : .accessory)
    }

    var isFrontmost: Bool { window?.isVisible == true && window?.isKeyWindow == true && NSApp.isActive }

    func toggle() { isFrontmost ? hide() : show() }

    func show() {
        let window = self.window ?? make()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        applyDockIcon()
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        window?.orderOut(nil)
        applyDockIcon()
    }

    /// Closing hides the window, so its state (selection, tab) survives the next click.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }

    private func make() -> NSWindow {
        let host = NSHostingController(rootView: MainWindow().environment(model))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.title = "EarShot"
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        if AppModel.launchFlags.demo {
            // Screenshots: a fixed size, never the user's saved frame.
            window.setContentSize(NSSize(width: 1280, height: 800))
            window.center()
        } else {
            window.setContentSize(NSSize(width: 1100, height: 700))
            window.setFrameAutosaveName("earshot.main")
            if !window.setFrameUsingName("earshot.main") { window.center() }
        }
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
            w.title = "Налаштування EarShot"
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
