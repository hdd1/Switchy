import AppKit
import Carbon
import Combine
import SwitchyCore

/// Иконка Switchy в строке меню (код текущей раскладки) и её меню.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let item: NSStatusItem
    private let menu = NSMenu()
    /// Открыть окно настроек.
    var onOpenSettings: (() -> Void)?
    private var pauseObserver: AnyCancellable?

    override init() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        menu.delegate = self
        item.menu = menu
        observeInputSourceChanges()
        pauseObserver = SettingsStore.shared.$isPaused
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        refresh()
    }

    /// Обновляет заголовок: код текущей раскладки; ⚠︎ — не хватает прав, ⏸ — пауза.
    func refresh() {
        guard let button = item.button else { return }
        let code = InputSources.current()?.shortCode ?? "??"
        if !Permissions.allGranted {
            button.title = "\(code)⚠︎"
            button.toolTip = String(localized: "Switchy: permissions required")
        } else if SettingsStore.shared.isPaused {
            button.title = "\(code)⏸"
            button.toolTip = String(localized: "Switchy is paused")
        } else {
            button.title = code
            button.toolTip = "Switchy"
        }
    }

    /// Система рассылает уведомление при любой смене раскладки (вручную, хоткеем, программно).
    private func observeInputSourceChanges() {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let header = NSMenuItem(title: "Switchy \(version)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Раскладки: текущая отмечена галочкой, клик — переключить.
        let currentID = InputSources.current()?.id
        for source in InputSources.enabled() {
            let entry = NSMenuItem(
                title: String(localized: "\(source.shortCode)  \(source.name)"),
                action: #selector(selectSource(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = source.id
            entry.state = source.id == currentID ? .on : .off
            menu.addItem(entry)
        }

        menu.addItem(.separator())
        addPermissionItem(
            title: String(localized: "Accessibility"),
            granted: Permissions.accessibility,
            action: #selector(openAccessibility)
        )
        addPermissionItem(
            title: String(localized: "Input Monitoring"),
            granted: Permissions.inputMonitoring,
            action: #selector(openInputMonitoring)
        )

        if WindowLayoutController.systemPerDocumentSwitchingEnabled {
            let warn = NSMenuItem(
                title: String(localized: "⚠️ Turn off the system “document input source” option…"),
                action: #selector(openKeyboardSettings), keyEquivalent: ""
            )
            warn.target = self
            warn.toolTip = String(localized: "Keyboard → Input Sources → Edit… → “Automatically switch to a document’s input source”. Switchy remembers window layouts itself.")
            menu.addItem(warn)
        }

        menu.addItem(.separator())
        let diagnostics = NSMenuItem(title: String(localized: "Field Diagnostics (in 3 s)…"),
                                     action: #selector(fieldDiagnostics), keyEquivalent: "")
        diagnostics.target = self
        menu.addItem(diagnostics)
        let pause = NSMenuItem(title: String(localized: "Pause"), action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        pause.state = SettingsStore.shared.isPaused ? .on : .off
        menu.addItem(pause)
        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: String(localized: "Quit"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func addPermissionItem(title: String, granted: Bool, action: Selector) {
        let text = granted ? String(localized: "✅ \(title)") : String(localized: "⚠️ \(title) — open settings…")
        let item = NSMenuItem(title: text, action: granted ? nil : action, keyEquivalent: "")
        item.target = self
        item.isEnabled = !granted
        menu.addItem(item)
    }

    @objc private func selectSource(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        InputSources.select(id: id)
    }

    @objc private func openAccessibility() { Permissions.openAccessibilitySettings() }
    @objc private func openInputMonitoring() { Permissions.openInputMonitoringSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func togglePause() { SettingsStore.shared.isPaused.toggle() }

    /// Через 3 с (успеть перейти в нужное поле) записывает, что AX знает о фокусном поле,
    /// в ~/Library/Logs/Switchy/field-diagnostics.txt и показывает файл.
    @objc private func fieldDiagnostics() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            let report = FieldInspector.diagnostics()
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Switchy")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("field-diagnostics.txt")
            let entry = "=== \(Date())\n\(report)\n\n"
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(entry.utf8))
                try? handle.close()
            } else {
                try? Data(entry.utf8).write(to: file)
            }
            NSSound(named: "Glass")?.play()
        }
    }
    @objc private func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
