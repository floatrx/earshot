import AppKit

/// The symbol the status item shows; the pure part, under test.
enum StatusIcon {
    static func symbol(recording: Bool, processing: Bool) -> String {
        recording ? MenuBarSymbols.recording : processing ? MenuBarSymbols.processing : MenuBarSymbols.idle
    }
}

/// The menu-bar item. Left click shows or hides the window; right click opens a short menu.
@MainActor
final class StatusItemController: NSObject {
    private let model: AppModel
    private let window: MainWindowController
    private let settings: SettingsWindowController
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var ticker: Timer?
    private var shown: (symbol: String, title: String)?

    init(model: AppModel, window: MainWindowController, settings: SettingsWindowController) {
        self.model = model
        self.window = window
        self.settings = settings
        super.init()
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        // Tabular digits: the timer must not change width every second.
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.imagePosition = .imageLeading
        refresh()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        let recording = model.recorder.isRecording
        let symbol = StatusIcon.symbol(recording: recording, processing: model.runner.current != nil)
        let title = recording ? " " + Duration.seconds(model.recorder.elapsed).formatted(.time(pattern: .minuteSecond)) : ""
        guard shown?.symbol != symbol || shown?.title != title, let button = item.button else { return }
        shown = (symbol, title)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "EarShot")
        if recording {
            button.image = image?.withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            button.image?.isTemplate = false
        } else {
            image?.isTemplate = true
            button.image = image
        }
        button.title = title
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            window.toggle()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        if model.recorder.isRecording {
            menu.addItem(action("Зупинити запис", #selector(stopRecording)))
            menu.addItem(action("Позначити момент (⌃⌥B)", #selector(addMark)))
        } else {
            menu.addItem(action("Почати запис (\(lastProject))", #selector(startRecording)))
        }
        menu.addItem(.separator())
        menu.addItem(action("Відкрити EarShot", #selector(openWindow)))
        menu.addItem(action("Налаштування…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(action("Вийти", #selector(quit), key: "q"))
        guard let button = item.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    private var lastProject: String {
        UserDefaults.standard.string(forKey: "lastManualProject") ?? ProjectStore.inbox
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func startRecording() { model.startManualRecording(project: lastProject) }
    @objc private func stopRecording() { model.stopRecording() }
    @objc private func addMark() { model.addMark() }
    @objc private func openWindow() { window.show() }
    @objc private func openSettings() { settings.show() }
    @objc private func quit() { NSApp.terminate(nil) }   // applicationShouldTerminate stops a recording
}
