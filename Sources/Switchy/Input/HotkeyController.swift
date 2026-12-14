import AppKit
import SwitchyCore

/// Связывает перехватчик событий, движок хоткеев, буфер набора и действия.
@MainActor
final class HotkeyController {
    private let tap = EventTap()
    private var engine = HotkeyEngine()
    private let store = SettingsStore.shared
    let typing = TypingController()
    /// Хоткей истории буфера обмена.
    var onClipboardHistory: (() -> Void)?

    init() {
        tap.handler = { [weak self] type, event in
            self?.handle(type: type, event: event) ?? false
        }
        tap.onDisabled = { [weak self] in
            // Часть нажатий могла пройти мимо: набранное неполное — лучше не переводить ничего,
            // чем перевести огрызок.
            self?.engine.resetState()
            self?.typing.reset()
        }
        store.observe { [weak self] settings in
            self?.engine.bindings = settings.hotkeyBindings(includeClipboard: true)
        }
    }

    @discardableResult
    func start() -> Bool { tap.start() }

    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        // Во время записи хоткея в настройках ничего не перехватываем.
        if store.isRecordingHotkey || store.isPaused { return false }

        guard let keyEvent = KeyEvent(cgType: type, event: event) else { return false }
        // Время самого события, а не момента обработки: под нагрузкой обработка запаздывает,
        // и настоящий тап выглядел бы долгим удержанием.
        let time = NSEvent(cgEvent: event)?.timestamp ?? ProcessInfo.processInfo.systemUptime
        let result = engine.process(keyEvent, at: time)

        if !result.swallow {
            switch keyEvent {
            case let .keyDown(keyCode, modifiers, _):
                typing.keyDown(keyCode: keyCode, modifiers: modifiers,
                               capsLock: event.flags.contains(.maskAlphaShift), at: time)
            case .mouseDown:
                typing.reset()
            default:
                break
            }
        }

        if let action = result.action {
            // Само действие — после возврата из обработчика: обработчик должен отвечать мгновенно.
            Task { @MainActor [weak self] in self?.perform(action) }
        }
        return result.swallow
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case let .selectLayout(id):
            typing.selectLayout(id: id)
        case .convert:
            typing.convert()
        case .clipboardHistory:
            onClipboardHistory?()
        }
    }
}
