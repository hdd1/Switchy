import AppKit
import ApplicationServices

/// Чтение состояния текстового поля через Accessibility (только для «положительных» решений:
/// если AX ничего не отдаёт или отдаёт странное — Switchy ведёт себя как обычно).
@MainActor
enum FieldInspector {
    /// Сколько ждать ответа чужого приложения на AX-запрос. По умолчанию macOS ждёт несколько секунд,
    /// и всё это время главный поток (а с ним и перехватчик клавиатуры) стоит — под нагрузкой
    /// система успевает отключить перехватчик, и нажатия теряются.
    static let messagingTimeout: Float = 0.25

    /// Ограничивает ожидание AX-ответов для всего процесса.
    static func limitMessagingTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
    }

    /// Фокусный элемент (текстовое поле) активного приложения.
    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    /// Программа, которой принадлежит фокусное поле (bundle id, иначе имя исполняемого файла).
    /// Не то же самое, что активная программа: Spotlight показывает поле поверх, не становясь активным.
    static func focusedFieldOwner() -> String? {
        guard let element = focusedElement() else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return nil }
        if let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier { return id }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "pid \(pid)" }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path).lastPathComponent
    }

    static func stringAttribute(_ name: String, of element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    /// Текст фокусного **поля поиска** (Spotlight, поиск в программах и на сайтах) или `nil`,
    /// если фокус не в поле поиска или текст не читается.
    static func searchFieldValue() -> String? {
        guard let element = focusedElement(),
              stringAttribute(kAXSubroleAttribute, of: element) == kAXSearchFieldSubrole else { return nil }
        return stringAttribute(kAXValueAttribute, of: element)
    }

    /// Тип фокусного поля и владелец — для журнала (без текста).
    static func describeFocusedField() -> String {
        guard let element = focusedElement() else { return "no focused element" }
        let role = stringAttribute(kAXRoleAttribute, of: element) ?? "?"
        let subrole = stringAttribute(kAXSubroleAttribute, of: element) ?? "-"
        return "\(role)/\(subrole), owner \(focusedFieldOwner() ?? "?")"
    }

    static func selectedRange(of element: AXUIElement) -> CFRange? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(ref as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    static func string(of element: AXUIElement, in range: CFRange) -> String? {
        guard range.location >= 0, range.length >= 0 else { return nil }
        var cfRange = range
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var ref: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, value, &ref
        ) == .success else { return nil }
        return ref as? String
    }

    /// Есть ли после курсора выделенная «подсказка» автодополнения (Spotlight, адресная строка
    /// браузера…), которую первый Backspace сотрёт вместо символа. Только положительный ответ:
    /// выделение непустое **и** прямо перед ним стоит `textBeforeCursor`.
    static func hasInlineCompletion(after textBeforeCursor: String) -> Bool {
        let length = textBeforeCursor.utf16.count
        guard length > 0,
              let element = focusedElement(),
              let selection = selectedRange(of: element),
              selection.length > 0,
              selection.location >= length,
              let before = string(of: element, in: CFRange(location: selection.location - length, length: length))
        else { return false }
        return before == textBeforeCursor
    }

    /// Диагностика: всё, что AX рассказывает о фокусном поле (для разбора поведения конкретной программы).
    static func diagnostics() -> String {
        var lines: [String] = []
        let app = NSWorkspace.shared.frontmostApplication
        lines.append("App: \(app?.localizedName ?? "?") (\(app?.bundleIdentifier ?? "?"))")
        guard let element = focusedElement() else {
            lines.append("Focused element: not available")
            return lines.joined(separator: "\n")
        }
        lines.append("Field owner: \(focusedFieldOwner() ?? "?")")
        func attribute(_ name: String) -> String {
            var ref: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, name as CFString, &ref)
            guard error == .success, let ref else { return "— (\(error.rawValue))" }
            if CFGetTypeID(ref) == AXValueGetTypeID() {
                var range = CFRange()
                if AXValueGetValue(ref as! AXValue, .cfRange, &range) { return "{\(range.location), \(range.length)}" }
            }
            return "«\(String(describing: ref))»"
        }
        for name in ["AXRole", "AXSubrole", "AXRoleDescription", "AXValue", "AXSelectedText",
                     "AXSelectedTextRange", "AXNumberOfCharacters", "AXPlaceholderValue"] {
            lines.append("\(name): \(attribute(name))")
        }
        if let range = selectedRange(of: element) {
            let start = max(0, range.location - 20)
            let before = string(of: element, in: CFRange(location: start, length: range.location - start)) ?? "—"
            lines.append("Before cursor (up to 20 chars): «\(before)»")
        }
        return lines.joined(separator: "\n")
    }
}
