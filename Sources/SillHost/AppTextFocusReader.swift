import ApplicationServices

enum AppTextFocusReader {
    private static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        return app
    }

    /// Some apps publish their editor only after an accessibility client requests the full tree.
    /// A setter can time out while the app builds that tree, so the focus read is the confirmation.
    static func prepare(in pid: pid_t) {
        let app = application(pid)
        let key = "AXEnhancedUserInterface" as CFString
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, key, &value) == .success,
              let enabled = value as? Bool, !enabled else { return }
        AXUIElementSetAttributeValue(app, key, kCFBooleanTrue)
    }

    static func focusedEditor(in pid: pid_t, at point: CGPoint) -> Bool? {
        let app = application(pid)
        var raw: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
           let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
            return isEditor(raw as! AXUIElement)
        }
        // The click can already hit an editor before the app publishes its focus.
        // An unresolved hit stays unknown so the caller can retry.
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              let hit, isEditor(hit) == true else { return nil }
        return true
    }

    private static func isEditor(_ element: AXUIElement) -> Bool? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success else { return nil }
        if let role = role as? String, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return true }
        // Web contenteditable controls may report AXGroup. Editable text selections support writes.
        var editable: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editable) == .success,
           let editable = editable as? Bool { return editable }
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &writable) == .success && writable.boolValue
    }
}
